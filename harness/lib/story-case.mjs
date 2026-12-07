// SPDX-License-Identifier: GPL-3.0-or-later

// One case of the story sweep: a pair of games, the pre-state of one story row, the two players put where the order says, the
// trigger, a bot that plays both screens, and the invariants (harness/lib/invariants.mjs).
//
//   runCase({ g, row, plan, order, netKey, states }) -> { status: 'pass'|'fail'|'skip', code, detail, frames, secs }
//
// The two players start from the `littleroot` state (new game), get the row's flags and vars written into both games, are
// teleported next to the trigger with an in-memory `warp` script (a CMD_SCENE the stub starts like any scene: it does not exist in
// the game, it is bench-only like warpVia), and only then connect. Nothing here knows a ROM address: symbols come from lib/addr.mjs
// and the mailbox / follow modules the Lua client already has.
import { chainRules, applyChainRules } from './chain-rules.mjs';
import { join } from 'node:path';
import { Duo } from './duo.mjs';
import { KEY } from './emu.mjs';
import { A, pos, posStr, giveOwn, giveItem, POCKET_ORDER, setDex, setFlag, PLAYER_PARTY, battleMons, BATTLE_MONS, BATTLE_MON_BYTES, BATTLERS_COUNT, BM } from './game.mjs';
import { Bot, look, sig, tap, TICK, contestScreens } from './bot.mjs';
import { story, sharedDiff, gotPayload, luaErrors, stuckCode, STUCK_FRAMES, actors, npcDiff } from './invariants.mjs';
import { netConfig } from './netsim.mjs';
import { sym, K, PLACE } from './addr.mjs';
import { answersFor } from './story-answers.mjs';
import { teleportPress, turnAllowed } from './place-keys.mjs';
import { msgAny } from './msg.mjs';
import { drawnLua, drawnStats } from './drawn.mjs';
import { appendFileSync } from 'node:fs';
import { flagWatchLua, flagWatchDump } from './flagwatch.mjs';
import { warpWatchLua, warpWatchDump } from './warpwatch.mjs';
import { wipedRoot } from '../../tools/story-classify.mjs';

// main callbacks of long native animations (pret names, this ROM's addresses; the Thumb bit as gMain.callback2 holds them)
// (the Hall of Fame shows its Pokemon as sprites, outside the hashed video memory, and the credits hold a picture for long
// stretches: neither is stuck while the bot presses A). A name the game does not have (FireRed has no CB2_HallOfFame or
// CB2_StartCreditsSequence: "no counterpart" in its pinned.lua) is left out, not an error
const symIf = (name) => { try { return sym(name); } catch { return null; } };
export const LONG_SCENES = new Set([A.CB2_InGameTrade, symIf('CB2_DoHallOfFameScreen'), symIf('CB2_HallOfFame'), symIf('CB2_HofIdle'),
  symIf('CB2_StartCreditsSequence'), symIf('CB2_Credits')].filter(Boolean).map((a) => a | 1));

// ---- the ten orders: five placements times two networks
export const ORDERS = [
  { id: 'O1', first: 'A', partner: 'near' },    // Player 1 triggers, Player 2 stands near
  { id: 'O2', first: 'B', partner: 'near' },    // Player 2 triggers first
  { id: 'O3', first: 'both', partner: 'near' }, // both trigger on the same frame (distinct tiles when the map has them)
  { id: 'O4', first: 'A', partner: 'far' },     // Player 2 is on another map
  { id: 'O5', first: 'A', partner: 'menu' },    // Player 2 has the start menu open for MENU_FRAMES
];
export const MENU_ORDERS = [
  { id: 'D1', first: 'A', partner: 'near', b: { answers: ['alt'] } },
  { id: 'H1', first: 'A', partner: 'near', b: { answers: ['alt'] }, conflict: 'host' },
  { id: 'I1', first: 'A', partner: 'near', b: { idle: 600 } },
];
export const NETS = { 0: null, 80: netConfig({ COOP_NET: '80/30', COOP_NET_SEED: '1' }) };
export const MENU_FRAMES = 600;
const START_CLOSE_MAX = 1800; // frames after MENU_FRAMES the bench keeps pressing B on a start menu that stays open (the scene holds its keys)
const MAX_FRAMES = 9000;          // one case, in game frames after the first act
const STUCK_FRAMES_BATTLE = 6000; // see keepBattle
const MAX_FRAMES_BATTLE = 36000;
// a contest (Emerald's receptionist, then the hall's scene): the appeals, the results and the walk back take about 23000 frames from
// the first contest screen to the overworld, so the budget runs at least this long past it
const CONTEST_FRAMES = 30000;
const QUIET = 120;                // both free this long = the scene is over
const REACT_AFTER = 300;          // a free player acts again after this many quiet frames while it has no outcome yet
const MAX_ACTS = 3;
export const FAR = PLACE.far ?? [{ group: 0, map: 17, x: 36, y: 16 }, { group: 0, map: 9, x: 5, y: 10 }]; // Route 102's east corridor; Littleroot's door front (a game's own: PLACE.far)

export const caseName = (order, netKey) => `${order.id}@${netKey}`;

// The player's side of a battle (battlers 0 and 2) with the lead's species fights at `level` (PLACE.obeyLevel, see runCase) and,
// with PLACE.leadBoost, with its attack, defences, speed and accuracy at +6 (the stat stages, 12): Radical Red's optional bosses
// (the Power Plant's, Two Island's, the gym rematches: level 100 teams with set-up moves) knocked out the 999-stat lead's Tackle in
// most cases. The sweep checks the story writes after the battle, not the battle: the boost is written again every tick
// (an Intimidate or a Growl lowers it), in the engine's copy, the one game that holds the battle's Pokemon. PLACE.leadBoost.ability
// ([offset in the battle copy, ability id]): the lead's Tackle hits Ghosts too (Scrappy): those bosses' teams are Ghost types
// (Hoopa, Aegislash, Mimikyu, Dragapult) and a Normal move left them at full HP for 36000 frames (traced)
const BOOSTED = [1, 2, 3, 5, 6]; // pret's STAT_ATK, STAT_DEF, STAT_SPEED, STAT_SPDEF, STAT_ACC
async function leadInBattle(e, species, level, boost) {
  const n = await e.r8(BATTLERS_COUNT), at = K.BM_LEVEL ?? 0x2a;
  for (const b of [0, 2]) {
    if (b >= n) continue;
    const m = BATTLE_MONS + b * BATTLE_MON_BYTES;
    if ((await e.r16(m)) !== species) continue;
    if (level && (await e.r8(m + at)) !== level) await e.w8(m + at, level);
    if (boost) for (const k of BOOSTED) if ((await e.r8(m + BM.stages + k)) !== 12) await e.w8(m + BM.stages + k, 12);
    if (boost?.ability && (await e.r8(m + boost.ability[0])) !== boost.ability[1]) await e.w8(m + boost.ability[0], boost.ability[1]);
  }
}

// CFRU's obedience inputs in one game (PLACE.obeyCap): how many of its flags are set, the game-clear flag, the skip flags
// set, and the highest battle level that obeys there (null: a skip flag is set, every level obeys)
async function obeyCapOf(e) {
  const c = PLACE.obeyCap, sb1 = await e.r32(A.gSaveBlock1Ptr);
  const bit = async (f) => ((await e.r8(flagAddr(sb1, f))) >> (f & 7)) & 1;
  const clear = await bit(c.clear), off = [];
  let n = 0;
  for (const f of c.flags) n += await bit(f);
  for (const f of c.off) if (await bit(f)) off.push(f);
  return { n, clear, off, level: off.length ? null : c.levels[clear ? c.levels.length - 1 : n] };
}

// The lead's battle level in the battle on now in one game, for PLACE.obeyCap: the highest level that obeys there, or null (no write:
// the party's level 100) in a battle whose type CFRU never checks (PLACE.obeyCap.skipTypes: the mod's pair battle is a link battle)
async function obeyLevelOf(e) {
  if ((await e.r32(A.gBattleTypeFlags)) & PLACE.obeyCap.skipTypes) return null;
  return (await obeyCapOf(e)).level;
}

// Strong lead (level 100, own OT: it obeys); the bot always uses the first move, Tackle (Earthquake hurt the ally in doubles, and a Surf or Psychic animation froze a pair battle in the bench: observed in the bench)
export const STRONG = { species: 277, level: 100, exp: 1059860, hp: 999, stat: 999, moves: [[33, 35], [45, 40]] };
const isC0 = (row) => /^(InsideOfTruck|LittlerootTown|Route101)(_|$)/.test(row.map);

// ---- memory helpers
// CFRU (PLACE.extFlags / PLACE.extVars): the flags 0x900..0x18FF and the vars 0x5000..0x51FF are EWRAM arrays of their own
const flagAddr = (sb1, n) => (PLACE.extFlags && n >= 0x900 && n < 0x1900 ? PLACE.extFlags + ((n - 0x900) >> 3) : sb1 + K.SB1_FLAGS + (n >> 3));
const extVar = (id) => PLACE.extVars && id >= 0x5000 && id < 0x5200;
export const varAddr = (sb1, id) => (extVar(id) ? PLACE.extVars + (id - 0x5000) * 2 : sb1 + K.SB1_VARS + (id - 0x4000) * 2);
export async function applyPre(e, plan) {
  const sb1 = await e.r32(A.gSaveBlock1Ptr);
  const flags = Object.entries(plan.flags ?? {}), vars = Object.entries(plan.vars ?? {});
  if (!flags.length && !vars.length) return;
  const lines = ['local m = coop.client.env.mem'];
  for (const [id, v] of flags) {
    const n = Number(id), a = flagAddr(sb1, n);
    lines.push(`m.write8(${a}, ${v ? `m.read8(${a}) | ${1 << (n & 7)}` : `m.read8(${a}) & ${0xFF & ~(1 << (n & 7))}`})`);
  }
  for (const [id, v] of vars) {
    const idx = Number(id) - 0x4000;
    if (idx < 0 || (idx >= 256 && !extVar(Number(id)))) continue;
    const at = varAddr(sb1, Number(id));
    lines.push(`m.write8(${at}, ${v & 0xFF}) m.write8(${at + 1}, ${v >> 8})`);
  }
  await e.lua(lines.join('\n'));
}
export async function writeVar(e, id, v) {
  const sb1 = await e.r32(A.gSaveBlock1Ptr);
  await e.w16(varAddr(sb1, id), v);
}

// A frame row's var before the bench sets it: the next value that starts no frame script of the same map and var (row.busy,
// from the sweep: every frame row's value), so arriving on the map does not start another scene
export function offValue(row) {
  const busy = new Set(row.busy ?? []);
  let v = (row.val + 1) & 0xFFFF;
  while (busy.has(v) || v === row.val) v = (v + 1) & 0xFFFF;
  return v;
}

// An in-memory `warp` (opcode 0x39: group, map, warp id 0xFF, x, y) + waitstate + end, started as a scene: the bench's teleport.
// Waits for the new map's overworld with control; returns the position.
// door: the number of the destination map's own warp event (what walking through a door does). The player stands where that
// warp puts it and the map's arrival scenes start as for a player who walked in (a temp-var frame script such as the Champion room's
// is cleared by the load and starts at once). x and y are then ignored; the arrival is accepted on the map after a short settle.
export async function teleport(d, e, group, map, x, y, { max = 900, scene = false, again = true, door = null } = {}) {
  // the script command `warp` takes its tile as signed bytes (SetWarpDestination(s8 x, s8 y)): a tile past 127 reads as negative
  // and the game puts the player at the map's centre (Route 23 is 160 tall). Warp to the last tile it can name, then walk the rest
  // with a script's applymovement (it ignores walls, as the arrival scenes do)
  if (x > 127 || y > 127) {
    const bx = Math.min(x, 127), by = Math.min(y, 127);
    await teleport(d, e, group, map, bx, by, { max, scene, again });
    for (let dx = x - bx, dy = y - by; dx > 0 || dy > 0;) {
      const steps = [];
      while (dy > 0 && steps.length < 40) { steps.push(0x1D); dy--; } // walk_fast_down
      while (dx > 0 && steps.length < 40) { steps.push(0x20); dx--; } // walk_fast_right
      await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
        local b = string.pack("<BI2I4BI2B", 0x4F, 0xFF, base + 11, 0x51, 0xFF, 0x02) .. string.char(${steps.join(',')}, 0xFE)
        for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
        coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);
      await d.step(30 + steps.length * 8);
    }
    for (let used = 0; used < max; used += 6) {
      const p = await pos(e), s = await look(e);
      if (p && p.group === group && p.map === map && p.x === x && p.y === y && s.free) { await d.step(20); return p; }
      await d.step(6);
    }
    throw new Error(`teleport to ${group}:${map} (${x},${y}) did not arrive: ${JSON.stringify(await pos(e))}`);
  }
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.pack("<BBBBI2I2BB", 0x39, ${group}, ${map}, ${door ?? 0xFF}, ${x}, ${y}, 0x27, 0x02)
    for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);
  await d.step(30);
  if (door !== null) {
    for (let used = 0; used < max; used += 6) {
      const p = await pos(e);
      if (p && p.group === group && p.map === map && used >= 60) { await d.step(20); return pos(e); }
      await d.step(6);
    }
    throw new Error(`door arrival at ${group}:${map} did not happen: ${JSON.stringify(await pos(e))}`);
  }
  for (let used = 0; used < max; used += 6) {
    const p = await pos(e), s = await look(e);
    if (process.env.COOP_SWEEP_TRACE === '4' && used % 60 === 0) console.error(`  teleport ${e.name} -> ${group}:${map} (${x},${y}) t=${used}: ${JSON.stringify(p)} free ${s.free} ${sig(s)}`);
    if (p && p.group === group && p.map === map && p.x === x && p.y === y && s.free) { await d.step(20); return p; }
    // a message of the arrival (May's house 1F opens with one) holds the script context: the warp script cannot start under it;
    // a trainer that saw the player on the destination tile starts the case's battle (lib/place-keys.mjs)
    const arrived = !!p && p.group === group && p.map === map && p.x === x && p.y === y;
    const trainer = !s.free && (await e.r16(A.gTrainerBattleOpponent_A)) !== 0;
    if (teleportPress({ arrived, trainer, free: s.free, used })) await tap(d, [[e, KEY.A]], 6, 6);
    if (scene && s.bat) return p;
    await d.step(6);
  }
  // a door or a map script moved the player one tile (a warp tile, a scripted step): same map, free, within one tile is fine
  const q = await pos(e), f = await look(e);
  if (q && q.group === group && q.map === map && Math.abs(q.x - x) <= 1 && Math.abs(q.y - y) <= 1 && (f.free || (q.x === x && q.y === y))) return q; // or in place with an arrival script still running
  // `scene`: the partner arriving late: the waiting player's scene may start at once and walk it to that player's tile
  if (scene && q && q.group === group && q.map === map && !f.free) return q;
  // an arrival scene of the map moved the player and ended (an Elite Four room walks the player in from its door with
  // applymovement, which ignores walls: Sidney's room left A at y -1): its state var is now set, a second warp stays put
  if (again && q && q.group === group && q.map === map && f.free) return teleport(d, e, group, map, x, y, { max, scene, again: false });
  throw new Error(`teleport to ${group}:${map} (${x},${y}) did not arrive: ${JSON.stringify(await pos(e))}`);
}

// Walkable tiles around (cx, cy) and the live objects, from a game's own map: { w, h, tile(x,y), elev(x,y), objs: [{ x, y, lid, id, elev }], me }
// elev is the map grid's elevation (bits 12-15 of the metatile entry), what the player takes on that tile
async function around(e, cx, cy, r = 9) {
  const s = await e.lua(`local f = require("lib.follow"); local c = coop.client; local m = c.env.mem
    local t, o, ev = {}, {}, {}
    local lw, grid = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8)
    for y = ${cy - r}, ${cy + r} do for x = ${cx - r}, ${cx + r} do
      local ok = f.walkable(m, x, y)
      t[#t + 1] = ok and "1" or "0"
      ev[#ev + 1] = ok and string.format("%x", (m.read16(grid + ((y + f.MAP_OFFSET) * lw + x + f.MAP_OFFSET) * 2) >> 12) & 0xF) or "0"
    end end
    for i = 0, 15 do local ob = c.save:object(i); if ob.active then o[#o + 1] = ob.x .. "," .. ob.y .. "," .. ob.local_id .. "," .. i .. "," .. ob.elev end end
    local w, h = m.read32(f.BACKUP_LAYOUT) - 2 * f.MAP_OFFSET, m.read32(f.BACKUP_LAYOUT + 4) - 2 * f.MAP_OFFSET
    return table.concat(t) .. "|" .. table.concat(o, ";") .. "|" .. c.save:player_object_id() .. "|" .. w .. "," .. h .. "|" .. table.concat(ev)`);
  const [grid, objs, me, wh, elevs] = s.split('|');
  const side = 2 * r + 1;
  const [w, h] = wh.split(',').map(Number);
  const objects = objs ? objs.split(';').map((q) => { const [x, y, lid, id, elev] = q.split(',').map(Number); return { x, y, lid, id, elev }; }) : [];
  const inside = (x, y) => x >= 0 && y >= 0 && x < w && y < h && x >= cx - r && x <= cx + r && y >= cy - r && y <= cy + r;
  const meId = Number(me);
  return {
    w, h, objs: objects.filter((o) => o.id !== meId), me: objects.find((o) => o.id === meId),
    tile: (x, y) => inside(x, y) && grid[(y - (cy - r)) * side + (x - (cx - r))] === '1',
    elev: (x, y) => (inside(x, y) ? parseInt(elevs[(y - (cy - r)) * side + (x - (cx - r))], 16) : 0),
  };
}

// The four neighbours of (x, y) with the key that faces the centre from there
const NEIGH = [[0, 1, 'UP'], [0, -1, 'DOWN'], [-1, 0, 'RIGHT'], [1, 0, 'LEFT']];

// Where each player stands and what the trigger is: { P, Q, target } or { skip: reason }
function place(row, sur, order) {
  const occ = new Set(sur.objs.map((o) => `${o.x},${o.y}`));
  const free = (x, y) => sur.tile(x, y) && !occ.has(`${x},${y}`);
  let target = null, slots = [], act;
  if (row.src === 'npc') {
    const o = sur.objs.find((q) => q.lid === row.lid);
    if (!o) return { skip: 'NOT_STARTED:no-object' };
    target = [o.x, o.y]; act = 'talk';
    const level = (x, y) => { const e = sur.elev(x, y); return e === 0 || e === 15 || o.elev === 0 || e === o.elev; };
    slots = NEIGH.map(([dx, dy, k]) => ({ x: o.x + dx, y: o.y + dy, face: k })).filter((q) => level(q.x, q.y));
    // a service behind a counter (nurse, clerk): the game talks across a counter tile, two tiles from the NPC. The tile between
    // is solid (not walkable, no object) and the player stands on the far side; those slots come first
    if (row.ot?.kind === 0) {
      const across = NEIGH.map(([dx, dy, k]) => ({ x: o.x + 2 * dx, y: o.y + 2 * dy, face: k, mx: o.x + dx, my: o.y + dy }))
        .filter((q) => !sur.tile(q.mx, q.my) && !occ.has(`${q.mx},${q.my}`));
      slots = [...across, ...slots];
    }
  } else if (row.src === 'sign') {
    target = [row.tx, row.ty]; act = 'talk';
    const want = { 1: [0], 2: [1], 3: [2], 4: [3] }[row.kind] ?? [0, 1, 2, 3];
    slots = want.map((i) => ({ x: row.tx + NEIGH[i][0], y: row.ty + NEIGH[i][1], face: NEIGH[i][2] }));
  } else if (row.src === 'trigger') {
    target = [row.tx, row.ty]; act = 'step';
    slots = NEIGH.map(([dx, dy, k]) => ({ x: row.tx + dx, y: row.ty + dy, face: k }));
  } else if (row.src === 'frame') {
    act = 'var';
    // any floor near the middle of the map
    const cx = sur.w >> 1, cy = sur.h >> 1;
    for (let r = 0; r < 9 && slots.length < 6; r++) {
      for (let dy = -r; dy <= r; dy++) for (let dx = -r; dx <= r; dx++) {
        if (Math.max(Math.abs(dx), Math.abs(dy)) === r && sur.tile(cx + dx, cy + dy)) slots.push({ x: cx + dx, y: cy + dy, face: 'DOWN' });
      }
    }
  } else return { skip: 'NOT_STARTED:src' };
  const ok = slots.filter((s) => free(s.x, s.y));
  if (!ok.length) return { skip: 'NOT_STARTED:no-slot' };
  const P = { ...ok[0], act }, used = new Set([`${P.x},${P.y}`]);
  // both at the same counter at once: the second player stands on the same tile (two games, two players: the tile is free in each)
  if (order.first === 'both' && row.ot?.kind === 0) return { P, Q: { ...P }, target };
  // the partner: its own slot when both act; else the nearest floor tile 2-5 tiles from P that is not a slot of the trigger
  let Q = null;
  const taken = (x, y) => used.has(`${x},${y}`) || (target && x === target[0] && y === target[1]);
  if (order.first === 'both' && ok.length > 1) Q = { ...ok[1], act };
  else if (order.first === 'both') return { P, Q: { ...P }, target };
  if (!Q) {
    let best = null;
    for (let dy = -5; dy <= 5; dy++) {
      for (let dx = -5; dx <= 5; dx++) {
        const x = P.x + dx, y = P.y + dy, dist = Math.abs(dx) + Math.abs(dy);
        if (dist < 2 || dist > 5 || !free(x, y) || taken(x, y) || slots.some((s) => s.x === x && s.y === y)) continue;
        if (!best || dist < best.dist) best = { x, y, dist };
      }
    }
    if (!best && ok.length > 1) best = { x: ok[1].x, y: ok[1].y };
    if (!best) return { skip: 'NOT_STARTED:no-partner-slot' };
    Q = { x: best.x, y: best.y, face: 'DOWN', act: order.first === 'both' ? act : null };
  }
  return { P, Q, target };
}

// ---- the actions
async function doAct(d, e, who, row, wait = false) {
  if (!who?.act) return;
  if (who.act === 'talk') {
    // a wandering NPC (Route 11's youngster walks left and right) may be away from the tile in front: wait until it stands there
    if (wait && row.lid !== undefined) for (let i = 0; i < 100 && !(await npcInFront(e, row.lid)); i++) await d.step(6);
    if (process.env.COOP_SWEEP_TRACE) {
      const p = await pos(e), o = p ? await around(e, p.x, p.y, 3) : { objs: [] };
      console.error(`  act ${e.name} talk at ${JSON.stringify(p)} dir ${await e.lua('local p = coop.client.save:position(); return p and tostring(p.dir) or "-"')} npcInFront ${row.lid !== undefined ? await npcInFront(e, row.lid) : '-'} facesPartner ${await facesPartner(e)} objs ${o.objs.map((q) => `${q.lid}@${q.x},${q.y}`).join(' ')}`);
    }
    // A in front of the partner's avatar opens the trade menu (patches/coop.c trade_talk), never the row's scene: a scene that moved
    // the players can leave the partner on the tile this player faces. Not an act then.
    if (await facesPartner(e)) return;
    await tap(d, [[e, KEY.A]], 4, 20);
  }
  else if (who.act === 'step') await tap(d, [[e, KEY[who.face]]], 22, 12); // one step toward the trigger tile
  else if (who.act === 'var') await writeVar(e, row.var, row.val);
  else if (who.act === 'arrive') await teleport(d, e, who.to.group, who.to.map, 0, 0, { door: who.to.door });
}
// Is the object with this local id on the tile the player faces?
async function npcInFront(e, lid) {
  return (await e.lua(`local c = coop.client; local p = c.save:position(); if not p then return "true" end
    local d = ({ [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } })[p.dir]
    if not d then return "true" end
    for _, i in ipairs(c.save:objects_with(${lid})) do local o = c.save:object(i)
      if o.active and o.x == p.x + d[1] and o.y == p.y + d[2] then return "true" end end
    return "false"`)) === 'true';
}
// Is the partner's avatar (local id 0xF1, lib/mailbox.lua PARTNER_LOCAL_ID) on the tile this player faces?
async function facesPartner(e) {
  return (await e.lua(`local c = coop.client; local p = c.save:position(); if not p then return "false" end
    local d = ({ [1] = { 0, 1 }, [2] = { 0, -1 }, [3] = { -1, 0 }, [4] = { 1, 0 } })[p.dir]
    if not d then return "false" end
    for _, i in ipairs(c.save:objects_with(0xF1)) do local o = c.save:object(i)
      if o.active and o.x == p.x + d[1] and o.y == p.y + d[2] then return "true" end end
    return "false"`)) === 'true';
}
// the key that makes a player face the target, without moving (the tile in front is solid for npc / sign); never under a scene
// the arrival started, and never toward the way it already faces (lib/place-keys.mjs: in a battle's move menu it picks another
// move; facing a trigger tile it steps onto it)
const turn = async (d, e, face) => {
  const dir = Number(await e.lua('local p = coop.client.save:position(); return p and p.dir or 0'));
  if (turnAllowed({ free: (await look(e)).free, dir, face })) await tap(d, [[e, KEY[face]]], 8, 12);
};

// Gen 3 text to ASCII (letters, digits, the common marks; anything else as '~'): the trace's battle messages
const battleText = (b) => { let o = ''; for (const c of b) { if (c === 0xff) break; o += c === 0 ? ' ' : c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5) : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0xab ? '!' : c === 0xad ? '.' : c === 0xb4 ? "'" : c === 0xfe ? '/' : '~'; } return o; };
async function hasOutcome(e, plan, before, x) {
  if (!plan.payload) return false; // nothing to wait for: the quiet window decides
  return x?.seen || gotPayload(await story(e), plan.payload, before);
}
// An outcome can be transient: the cable car sets VAR_CABLE_CAR_STATION_STATE for the ride and the arrival's ExitCableCar
// sets it back to 0; the dex upgrade scene clears FLAG_HIDE_LITTLEROOT_TOWN_RIVAL in Littleroot and the lab's half sets it
// again. While a scene runs, the var or flag is read every tick; once it left its old value (a flag: took the row's value)
// the outcome counts.
async function sawVar(e, plan, before) {
  const { kind, id } = plan.payload, sb1 = await e.r32(A.gSaveBlock1Ptr);
  if (kind === 'flag') return ((await e.r8(flagAddr(sb1, id))) >> (id & 7) & 1) === plan.payload.value && !before.flagFrom?.get(e);
  const v = await e.r16(varAddr(sb1, id));
  return plan.payload.value !== undefined ? v === plan.payload.value : v !== (before.vars.get(id) ?? 0);
}

// ---- the case
// from (optional): { A, B } savestate paths that replace states.littleroot (the credits chain starts a stretch from the last one's state)
// setup (optional): async (d) => {}, run once both games are connected (shared-scene-ghost-behind installs its recorder there)
// check (optional): async ({ d, fromA, fromB, busy }) => [failure codes] (busy: { A, B }, whether that player ever lost control), run after the case settled and before the games close; a
// scenario (harness/scenarios/trainer-sequence-winstrates.mjs) uses it to look at what the row left in both games
export async function runCase({ g, row, plan: plan0, order, netKey, states, walkers = null, check = null, setup = null, from = null, after = null }) {
  const t0 = Date.now();
  // an exclusive pick's root (FireRed's balls and fossils): A's claim parks until B picks too, which a one-actor case never
  // does; the pick's own scenarios cover it (frlg-starters-pick, frlg-dojo-pick, frlg-fossil-pick)
  if (g.pickRoots?.has(row.addr)) return { status: 'skip', code: 'PICK_OWN', detail: '', frames: 0, secs: 0 };
  // a row the answers class as the bench's own limit (story-answers.mjs `skip`)
  const skipCode = answersFor(row.label ?? `0x${row.addr.toString(16).padStart(8, '0')}@${row.mapKey}`).skip;
  if (skipCode) return { status: 'skip', code: skipCode, detail: '', frames: 0, secs: 0 };
  // a root in script area the hack erased (PLACE.storyWiped: tools/story-classify.mjs wipedRoot): the trigger points at
  // nothing, so the game has no scene to play there
  if (PLACE.storyWiped && wipedRoot(g, row)) return { status: 'skip', code: 'DEAD_WIPED', detail: '', frames: 0, secs: 0 };
  // an ON_FRAME row starts when its var reaches its value: the pre-state keeps the var off it until the trigger writes it
  let plan = row.ot?.kind === 0 ? { ...plan0, payload: null } : row.src === 'frame' ? { ...plan0, vars: { ...plan0.vars, [row.var]: offValue(row) } } : plan0;
  // a row that is not a frame scene itself, on a map that has some: a frame var left at a scene's value (0 on a fresh save) starts
  // that scene on arrival and the bench never gets control at the row's tile; move it to a value no scene of the map uses
  for (const [v, vals] of Object.entries(row.frameVars ?? {})) {
    const cur = plan.vars[v] ?? 0;
    if (vals.includes(cur)) plan = { ...plan, vars: { ...plan.vars, [v]: offValue({ val: cur, busy: vals }) } };
  }
  // a payload that CLEARS a flag is only observable when the flag starts set (the solver's pre-state leaves it 0): on a CFRU hack
  // (Radical Red) start it set, as the game has it before the script hides or shows what it guards
  if (PLACE.extFlags && plan.payload?.kind === 'flag' && plan.payload.value === 0 && plan.flags?.[plan.payload.id] === undefined) {
    plan = { ...plan, flags: { ...(plan.flags ?? {}), [plan.payload.id]: 1 } };
  }
  const net = NETS[netKey];
  const [grp, mp] = row.mapKey.split('.').map(Number);
  const d = await Duo.start({ stateA: from?.A ?? states.littleroot, stateB: from?.B ?? states.littleroot, net, checkpoints: false, apart: true });
  d.quiet = true;
  d.fast = true; // no timer sleep between chunks (Duo.step): 2.3x faster cases, same triage counts
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  const secs = () => (Date.now() - t0) / 1000;
  const laps = [];
  const lap = (what) => { if (process.env.COOP_SWEEP_TIMING) laps.push(`${what} ${secs().toFixed(1)}`); };
  lap('boot');
  try {
    // the stub is loaded by host / join; the placement happens before them, so load it now (what connecting does first)
    await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
    await d.step(30);
    lap('install');
    await Promise.all([applyPre(d.A, plan), applyPre(d.B, plan)]);
    // COOP_SWEEP_FLAGWATCH=<id>: who writes that flag and when, in each game (lib/flagwatch.mjs); printed at the end
    if (process.env.COOP_SWEEP_FLAGWATCH) {
      const src = flagWatchLua(Number(process.env.COOP_SWEEP_FLAGWATCH), { ctx: A.sGlobalScriptContext, status: A.sGlobalScriptContextStatus, cb2: A.gMain + 4 });
      await Promise.all([d.A.lua(src), d.B.lua(src)]);
    }
    // COOP_SWEEP_WARPWATCH=1: what moves each player between maps, frame by frame (lib/warpwatch.mjs); printed at the end
    if (process.env.COOP_SWEEP_WARPWATCH) {
      const src = warpWatchLua({ sb1: A.gSaveBlock1Ptr, dest: sym('sWarpDestination'), ctx: A.sGlobalScriptContext, status: A.sGlobalScriptContextStatus, cb2: A.gMain + 4, ql: symIf('gQuestLogState'),
        vars: (process.env.COOP_SWEEP_WARPWATCH_VARS ?? '').split(',').filter(Boolean).map(Number).map((id) => [id, K.SB1_VARS + (id - 0x4000) * 2]) });
      await Promise.all([d.A.lua(src), d.B.lua(src)]);
    }
    const ans = answersFor(row.label ?? `0x${row.addr.toString(16).padStart(8, '0')}@${row.mapKey}`); // as the sweep names a row without a label
    if (ans.outcome) plan = { ...plan, payload: ans.outcome };
    if (ans.alt && plan.payload) plan = { ...plan, payload: { ...plan.payload, alt: ans.alt } };
    // a game that checks obedience for the player's own Pokémon too (PLACE.obeyLevel: Radical Red) fights with the lead at the level
    // its badges make obey (PLACE.obeyBadges, highest first): at 100 it loafs around every turn and the battle never ends. The party
    // keeps level 100 (no EXP, so no level-up): a lead at the obedience level grew one level after its first win, and the level-up
    // recomputed its 999 stats from the species' base, so the next opponents outlasted the budget. Only the battle copy
    // (gBattleMons, which the obedience check reads) gets the lower level, once the battle is on (leadInBattle below). A row that
    // plays a trainer battle gets the badge that makes every level obey (PLACE.obeyBadges[0]) in both games: the solver's pre-state
    // holds only the badges the script asks for, and a level 10 lead (no badge) could not hurt the late opponents a row far into the
    // story meets (Radical Red's Sevii trainers: a level 10 Tackle took nothing off a 287 HP Garchomp in 36000 frames)
    // (ans.lend false: no badge, the level the state's badges give; an early-rival battle the player may lose, see story-answers)
    let obey = null, lent = [];
    if (PLACE.obeyLevel) {
      const sb1 = await d.A.r32(A.gSaveBlock1Ptr);
      obey = PLACE.obeyLevel;
      for (const [f, lv] of PLACE.obeyBadges ?? []) if (ans.flags?.includes(f) || (await d.A.r8(flagAddr(sb1, f))) >> (f & 7) & 1) { obey = lv; break; }
      const battleRow = row.family === 'F4a' || row.family === 'F4b' || row.x?.trainers > 0;
      if (battleRow && ans.lend !== false && PLACE.obeyBadges?.length && obey < PLACE.obeyBadges[0][1]) { lent = [PLACE.obeyBadges[0][0]]; obey = PLACE.obeyBadges[0][1]; }
    }
    if (PLACE.obeyCap) obey = 'cap';
    // Randomized trainers (COOP_CHAIN_RULES with rnd_trainers): a gym team may hold a Ghost (Juan's Misdreavus: "It doesn't affect",
    // the bot's Tackle ran its PP down for ever). The bot always uses the first move, so it is Wing Attack
    // (Flying, hits every type), not Tackle (Normal, no effect on a Ghost)
    const rndMoves = chainRules()?.rnd_trainers && chainRules().rnd_trainers !== 'off' ? { moves: [[17, 35], [45, 40]] } : {};
    const lead = { ...STRONG, ...rndMoves, ...(ans.lead ?? {}) };
    if (process.env.COOP_SWEEP_TRACE && obey) console.error(`  lead fights at level ${obey === 'cap' ? "its game's obedience cap" : obey} (obedience)`);
    const svc = row.ot?.kind === 0; // a per-player service (kind 0): the lead starts hurt, the case checks who got healed
    if (!isC0(row)) {
      await giveOwn(d.A, lead); await giveOwn(d.B, lead);
      // a double battle needs two Pokemon that can fight (Tate and Liza refuse a lone player): the same strong one in slot 1
      if (ans.second) for (const e of [d.A, d.B]) await giveOwn(e, { ...lead, slot: 1, ...(typeof ans.second === 'number' ? { species: ans.second } : {}) }); // a number: that species (the Sealed Chamber wants the lead Wailord and the last Relicanth)
      // Repel (the game's own, with the level 100 lead it keeps every wild Pokemon away): the placement's turn toward the target is a
      // turn in place, and the game rolls a wild encounter at the end of a turn in place on a grass or cave tile (pret
      // UpdatePlayerAvatarTransitionState: T_TILE_CENTER unless the anim is stationary and not a turn). The bench then fought an
      // unplanned wild battle before the case (the BPGD Power Plant: a Pikachu whose Thunder Wave paralysed the lead for the Electrode)
      for (const e of [d.A, d.B]) await writeVar(e, K.VAR_REPEL_STEP_COUNT, 250);
    }
    if (svc) for (const e of [d.A, d.B]) await e.w16(PLAYER_PARTY + 86, 1);
    // an item entry is an id or [id, count]; PLACE.itemPocket (Radical Red): the pocket is the one the game's item table gives (struct
    // Item, PLACE.itemPocket = [row bytes, pocket offset]), since the hack's items left Gen 3's id ranges (a TM at 438)
    for (const it of ans.items ?? []) {
      const [id, n] = Array.isArray(it) ? it : [it, 1];
      const ip = PLACE.itemPocket, pk = ip ? POCKET_ORDER[(await d.A.r8(A.gItems + id * ip[0] + ip[1])) - 1] : null;
      await giveItem(d.A, id, n, pk); await giveItem(d.B, id, n, pk);
    }
    // a row whose script checks the money first (Radical Red's paid tutors and egg sellers): both players hold `money`
    if (ans.money) for (const e of [d.A, d.B]) await e.lua(`return tostring(coop.client.save:set_money(${ans.money}))`);
    for (const id of [...(ans.flags ?? []), ...lent]) { await setFlag(d.A, id); await setFlag(d.B, id); }
    if (ans.dex) { await setDex(d.A, ans.dex); await setDex(d.B, ans.dex); }
    for (const [id, v] of Object.entries(ans.vars ?? {})) for (const e of [d.A, d.B]) await writeVar(e, Number(id), v);
    for (const [off, v] of ans.sb1 ?? []) for (const e of [d.A, d.B]) await e.w16((await e.r32(A.gSaveBlock1Ptr)) + off, v);
    if (ans.copy) {
      for (const e of [d.A, d.B]) {
        const b = await e.rr((await e.r32(A.gSaveBlock1Ptr)) + ans.copy.sb1, ans.copy.len), to = ans.copy.to();
        for (let i = 0; i < b.length; i++) await e.w8(to + i, b[i]);
      }
    }
    lap('pre');
    // stage 1: A loads the row's map so its tiles can be read
    const sx = row.tx ?? 0, sy = row.ty ?? 0;
    // a row whose scene starts on arrival (a temp-var frame script, the Champion room and the Hall of Fame): both players wait on
    // the Littleroot door front, connected, and arrive through warp number `door` of the row's map (the map is not loaded in advance)
    const door = ans.door ?? null;
    let pl;
    if (door !== null) {
      const to = { group: grp, map: mp, door };
      pl = { P: { ...FAR[1], face: 'DOWN', act: 'arrive', to }, Q: { ...FAR[1], face: 'DOWN', act: 'arrive', to }, target: null };
    } else {
      // stage1: a start tile off the warp (a door mat: a later same-map teleport from it leaves the player on the mat)
      const s1 = ans.stage1 ?? [Math.max(sx, 0), Math.max(sy, 0)];
      await teleport(d, d.A, grp, mp, s1[0], s1[1]);
      // the tiles and live objects are read around the trigger, or around stage1 when the answers give one (an NPC that the map's
      // own scripts moved away from its template tile is live only near where it stands now)
      pl = place(row, ans.stage1 ? await around(d.A, s1[0], s1[1]) : await around(d.A, sx || 4, sy || 4), order);
    }
    if (pl.skip) return { status: 'skip', code: pl.skip, detail: '', frames: 0, secs: secs() };
    lap('stage1');
    const { P, Q } = pl;
    // the players, by who triggers first
    const firstE = order.first === 'B' ? d.B : d.A, otherE = firstE === d.A ? d.B : d.A;
    const stand = new Map([[firstE, P], [otherE, Q]]);
    const nearQ = Q;
    if (order.partner === 'far') {
      const far = FAR.find((f) => !(f.group === grp && f.map === mp));
      stand.set(otherE, { ...far, far: true, face: 'DOWN', act: null });
    }
    for (const e of [otherE, firstE]) {
      const s = stand.get(e);
      const at = s.far || door !== null ? s : { group: grp, map: mp, x: s.x, y: s.y };
      await teleport(d, e, at.group, at.map, at.x, at.y);
      if (process.env.COOP_SWEEP_TRACE) { const p = await pos(e), o = await around(e, p.x, p.y, 3); console.error(`  teleported ${e.name} to ${JSON.stringify(p)} objs ${o.objs.map((q) => `${q.lid}@${q.x},${q.y}`).join(' ')}`); }
    }
    for (const e of [firstE, otherE]) {
      const s = stand.get(e);
      if (!s.far && (s.act === 'talk' || s.act === 'step')) await turn(d, e, s.face);
    }
    // the temp flags (0x00-0x1F) and temp vars are cleared by every map load (the teleports above): a row whose script reads one the plan set (the Sea
    // Cottage PC: "Bill is in the teleporter") gets them written again once both players stand in place
    if (ans.tempFlags) {
      const temps = Object.fromEntries(Object.entries(plan.flags ?? {}).filter(([id]) => Number(id) < 0x20));
      // the temp vars (0x4000-0x400F) too: Pallet Town's sign lady reads VAR_TEMP_2, Vermilion's trash cans VAR_TEMP_1
      const tempVars = Object.fromEntries(Object.entries({ ...(plan.vars ?? {}), ...(ans.vars ?? {}) }).filter(([id]) => Number(id) >= 0x4000 && Number(id) < 0x4010));
      await Promise.all([applyPre(d.A, { flags: temps, vars: tempVars }), applyPre(d.B, { flags: temps, vars: tempVars })]);
    }
    lap('placed');
    if (process.env.COOP_SWEEP_TRACE) {
      console.error(`placed: target ${pl.target} P ${JSON.stringify(P)} Q ${JSON.stringify(Q)}`);
      for (const e of [d.A, d.B]) {
        const p = await pos(e), o = await around(e, p.x, p.y, 3);
        console.error(`  ${e.name} at ${JSON.stringify(p)} facing ${await e.lua('local p = coop.client.save:position(); return p and tostring(p.dir) or "- (no overworld position: a scene or a battle started)"')} objs ${o.objs.map((q) => `${q.lid}@${q.x},${q.y}`).join(' ')}`);
      }
    }
    // COOP_SIBLINGS=mixed: the setting `siblings` = "mixed" and the two genders different, as the intro
    // leaves them (A the boy, B the girl): each game takes its own branch of a checkplayergender script. The host's rule travels to B
    // at connect. `boxes` records each game's message boxes from here on (the script position of every new box, in order).
    const mixed = process.env.COOP_SIBLINGS === 'mixed';
    if (mixed) {
      await d.B.w8((await d.B.r32(sym('gSaveBlock2Ptr'))) + 8, 1);
      await d.A.lua('coop.client:set_rule("siblings", "mixed")');
      // the bench's rule table is sparse (no portal settings merge the defaults in): say the game's own default dialogue mode out loud
      if (process.env.COOP_BENCH_DIALOGUE === 'default') await d.A.lua('coop.client:set_rule("dialogue", "both")');
    }
    await d.connect();
    // COOP_CHAIN_RULES (harness/lib/chain-rules.mjs): the credits chain's randomizer / Nuzlocke run; a rule that does not take is a red
    const chainR = chainRules();
    if (chainR) {
      const cr = await applyChainRules(d, chainR);
      if (!cr.ok) throw new Error(`CHAIN_RULES not applied: ${cr.want} | A ${cr.a} | B ${cr.b}`);
    }
    if (setup) await setup(d);
    // COOP_DRAWN=<file>: the drawn-tile recorder (lib/drawn.mjs) runs in both games; one block per case is appended to the file
    if (process.env.COOP_DRAWN) await Promise.all([d.A, d.B].map((e) => e.lua(drawnLua)));
    // COOP_NPC_OFF=1: the NPC A/B: the NPC sync's per-frame tick does nothing in either game, as before the sync existed
    if (process.env.COOP_NPC_OFF) await Promise.all([d.A, d.B].map((e) => e.lua('coop.client._npc_tick = function() end')));
    await d.step(120 + (net ? 60 : 0));
    if (mixed) {
      const rec = `if not sib_boxes then sib_boxes = { n = 0, last = nil, list = {} }
        callbacks:add("frame", function()
          local c = coop and coop.client
          if not c then return end
          local w = c.screen:_wait()
          if w and w.kind == "box" and w.ready and w.base ~= sib_boxes.last then
            sib_boxes.last = w.base; sib_boxes.n = sib_boxes.n + 1; sib_boxes.list[#sib_boxes.list + 1] = w.base .. (c.screen.shared and "+s" or "-s") .. c.screen.mode:sub(1, 1) .. (c.screen.together and "T" or "t")
          elseif not w then sib_boxes.last = nil end
        end)
      end return "ok"`;
      await Promise.all([d.A.lua(rec), d.B.lua(rec)]);
    }
    if (order.conflict) { await d.A.lua(`coop.client:set_rule("answer_conflict", "${order.conflict}")`); await d.step(60); }
    // a unique legendary's encounter is each player's own, never a shared scene (lib/loader.lua own_script, legendaries "each"):
    // only a player who met it gets its flag; the partner standing by is not expected to
    // a scene on a per-player state (a contest's: lib/flagpolicy.lua own_var) is each player's own the same way
    // a ground item's flag (lib/flagpolicy.lua item) is each player's own too: a hack's own item-ball script (Radical Red's, not in the
    // story table) reaches the sweep, and the partner who did not pick it up keeps their copy
    const ownScene = (plan.payload?.kind === 'flag'
      && (await d.A.lua(`local p = require("lib.flagpolicy"); return p.legend[${plan.payload.id}] == true or p.item(${plan.payload.id})`)) === 'true')
      || (row.src === 'frame' && (await d.A.lua(`return require("lib.flagpolicy").own_var(${row.var})`)) === 'true');
    lap('connected');

    // ---- play
    const ansB = order.b?.answers ? [...order.b.answers, ...(ans.B ?? ans.A ?? []).slice(1)] : ans.B ?? ans.A;
    // a row whose script holds the in-game trade scene: the bot picks the party slot of the species the trader asks for (bot.mjs prepare)
    // the bot picks the party slot of the species a trader asks for (bot.mjs prepare); not gated by the scan's names: a hack's script
    // indexes do not map to the pret special names (Radical Red's Clifton shows none), the variable the script sets is the evidence
    const trade = ans.trade === false ? null : { give: (e, species, slot, count) => giveOwn(e, { ...lead, species, slot, count }) };
    const bots = new Map([[d.A, new Bot(d.A, { answers: ans.A, screens: ans.screens, leaveShop: ans.leaveShop, leaveParty: ans.leaveParty, trade, holdAnswer: !order.b?.answers })], [d.B, new Bot(d.B, { answers: ansB, idle: order.b?.idle, screens: ans.screens, leaveShop: ans.leaveShop, leaveParty: ans.leaveParty, trade, holdAnswer: !order.b?.answers })]]);
    for (const b of bots.values()) await b.arm();
    const capOf = new Map(); // obeyLevelOf per game for the battle on now (PLACE.obeyCap)
    const st = new Map([d.A, d.B].map((e) => [e, { everBusy: false, lastAct: -1e9, acts: 0, lastBusy: -1e9, hist: [], histPc: [] }]));
    const keep = Math.ceil(STUCK_FRAMES / TICK);
    // a pair battle waits for the partner's game over the relay, in wall-clock time: under load (--jobs N) a turn can show the same
    // picture for a few thousand frames, so a battle is stuck only after a much longer stretch
    const keepBattle = Math.ceil(STUCK_FRAMES_BATTLE / TICK);
    let t = 0, doneAt = null, result = null;
    let shotDone = false;
    const before = { vars: new Map(Object.entries({ ...(plan.vars ?? {}), ...(ans.vars ?? {}) }).map(([k, v]) => [Number(k), v])) };
    // a flag outcome counts while the scene runs only for a game that did not hold the row's value already
    before.flagFrom = new Map();
    if (plan.payload?.kind === 'flag') for (const e of [d.A, d.B]) before.flagFrom.set(e, await sawVar(e, plan, before));
    const expects = (e) => !ownScene || order.first === 'both' || e === firstE || st.get(e).everBusy; // whose game must have it
    // NPC_DIFF: the row's self-moving actors (walkers) in both games, one sample per bot tick from before the first
    // act until both games are in the scene; then the follower's actors are compared with the asker's over the stretch the scene took to start.
    // "In the scene" = no control and no lock-step request still pending in that game: a follower that arrives late loses control
    // when its walk to the asker's tile starts, and its copies are placed only on the asker's go (zg's `n`), a few ticks later
    const lsWait = async (e) => (await e.lua('local i = coop.client.ls_in; return tostring(i ~= nil and i.state ~= nil)')) === 'true';
    let npcSeen = null;
    const nHist = [];
    if (walkers) nHist.push({ a: await actors(d.A, walkers), b: await actors(d.B, walkers), busyA: false, busyB: false });
    if (order.first === 'both') {
      // a wandering NPC: both wait for it to stand in front of the player (one wait, the bench steps once)
      if (row.lid !== undefined && row.src === 'npc') for (let i = 0; i < 100 && !(await npcInFront(d.A, row.lid) && await npcInFront(d.B, row.lid)); i++) await d.step(6);
      await Promise.all([doAct(d, d.A, stand.get(d.A), row), doAct(d, d.B, stand.get(d.B), row)]);
    }
    else await doAct(d, firstE, stand.get(firstE), row, true);
    if (process.env.COOP_SWEEP_TRACE === '4') console.error(`  after first act: A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
    // arriving through a door: the partner walks in right behind (unless it is the far case), and nobody arrives a second time
    if (door !== null && order.first !== 'both' && order.partner !== 'far') await doAct(d, otherE, stand.get(otherE), row);
    if (process.env.COOP_SWEEP_TRACE === '4') console.error(`  after second act: A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
    if (door !== null) for (const e of [d.A, d.B]) { const m = stand.get(e); if (m && !m.far) m.act = null; }
    for (const e of (order.first === 'both' || (door !== null && order.partner !== 'far') ? [d.A, d.B] : [firstE])) st.get(e).lastAct = 0;
    let startClosed = false, menuClosed = order.partner !== 'menu', arrived = row.ot?.kind === 0; // a service is never refused: the far partner stays far
    let startFns = new Set();
    if (!menuClosed) {
      const before0 = await taskFuncs(otherE);
      await tap(d, [[otherE, KEY.START]], 4, 8);
      startFns = new Set([...(await taskFuncs(otherE))].filter((f) => !before0.has(f)));
    }
    let budget = ans.budget ?? (row.family === 'F4a' || row.family === 'F4b' || row.x?.trainers > 0 ? MAX_FRAMES_BATTLE : MAX_FRAMES);
    while (t < budget && !result) {
      const looks = new Map([[d.A, await look(d.A)], [d.B, await look(d.B)]]);
      // COOP_SHOTS=<dir>: once, when both games show a waiting box and have shown
      // COOP_SHOTS_AT boxes (default 2), a picture of each game
      if (mixed && process.env.COOP_SHOTS && !shotDone && t > 0) {
        const up = async (e) => (await e.lua('local w = coop.client.screen:_wait(); return tostring(w ~= nil and w.kind == "box" and w.ready)')) === 'true';
        const n = async (e) => Number(await e.lua('return sib_boxes and sib_boxes.n or 0'));
        const at = Number(process.env.COOP_SHOTS_AT ?? 2);
        if ((await n(d.A)) >= at && (await n(d.B)) >= at && (await up(d.A)) && (await up(d.B))) {
          shotDone = true;
          await d.step(20); // the box fully printed
          for (const e of [d.A, d.B]) await e.shot(join(process.env.COOP_SHOTS, `script-${(row.label ?? 'row').replace(/[^A-Za-z0-9_]/g, '')}-${e.name}.png`));
        }
      }
      const keys = [];
      for (const e of [d.A, d.B]) {
        const s = looks.get(e), x = st.get(e);
        const inMenu = (!menuClosed || (startFns.size && !startClosed && !s.menu)) && e === otherE;
        if (obey === 'cap' && s.cb2 !== (A.BattleMainCB2 | 1)) capOf.delete(e);
        if ((obey || PLACE.leadBoost) && s.cb2 === (A.BattleMainCB2 | 1)) {
          if (obey === 'cap' && !capOf.has(e)) capOf.set(e, await obeyLevelOf(e));
          await leadInBattle(e, lead.species, obey === 'cap' ? capOf.get(e) : obey, PLACE.leadBoost);
        }
        if (!s.free && !inMenu) { x.everBusy = true; x.lastBusy = t; }
        if (!s.free && plan.payload && !x.seen && (await sawVar(e, plan, before))) x.seen = true;
        if (s.free || LONG_SCENES.has(s.cb2) || !menuClosed) { x.hist = []; x.histPc = []; }
        else { x.hist.push(sig(s)); x.histPc.push(s.pc); }
        if (!x.contest && contestScreens().has(s.cb2)) { x.contest = true; budget = Math.max(budget, t + CONTEST_FRAMES); }
        const kp = s.cb2 === (A.BattleMainCB2 | 1) ? keepBattle : keep;
        if (x.kp === keepBattle && kp !== keepBattle && x.hist.length) { x.hist = [sig(s)]; x.histPc = [s.pc]; }
        while (x.hist.length > Math.max(keep, keepBattle)) { x.hist.shift(); x.histPc.shift(); }
        x.kp = kp;
        if (inMenu) continue;
        await bots.get(e).prepare(s);
        const k = bots.get(e).next(s);
        if (k) keys.push([e, k]);
        else if (s.free) {
          // free and without the outcome yet: act again (the partner too, once the first actor had its chance)
          const mine = stand.get(e);
          const can = (e === firstE || order.first === 'both' || t >= REACT_AFTER) && mine && mine.act && !mine.far;
          // with a payload, until this game has it; without one, until a scene ran in either game
          const needs = plan.payload ? expects(e) && !(await hasOutcome(e, plan, before, st.get(e))) : !(st.get(d.A).everBusy || st.get(d.B).everBusy);
          if (can && x.acts < MAX_ACTS && t - x.lastAct >= REACT_AFTER && t - x.lastBusy >= QUIET && needs) {
            x.acts++; x.lastAct = t;
            if (mine.act === 'talk' && mine.face) { const p = await pos(e); if (p && p.x === mine.x && p.y === mine.y) await turn(d, e, mine.face); }
            await doAct(d, e, mine, row, true);
          }
        }
      }
      if (!arrived && order.partner === 'far' && t >= REACT_AFTER) {
        arrived = true;
        await otherE.lua('coop.client:invite_answer(true)');
        const q = nearQ;
        if (door !== null) await teleport(d, otherE, grp, mp, 0, 0, { door });
        else await teleport(d, otherE, grp, mp, q.x, q.y, { scene: true });
        stand.set(otherE, { ...q, act: order.first === 'both' && door === null ? q.act : null });
        st.get(firstE).lastAct = Math.min(st.get(firstE).lastAct, t - REACT_AFTER); // it may try again at once
      }
      if (!menuClosed && t >= MENU_FRAMES) {
        menuClosed = true;
        if (!(await look(otherE)).menu) { await tap(d, [[otherE, KEY.B]], 4, 8); await tap(d, [[otherE, KEY.B]], 4, 8); }
      }
      if (menuClosed && startFns.size && !startClosed && !(await look(otherE)).menu) {
        if ([...(await taskFuncs(otherE))].some((f) => startFns.has(f)) && t < MENU_FRAMES + START_CLOSE_MAX) await tap(d, [[otherE, KEY.B]], 4, 8);
        else startClosed = true;
      }
      if (process.env.COOP_SWEEP_TRACE === '4' && (t % 180 < 18 || t < 240)) console.error(`  at t=${t} A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
      if (process.env.COOP_SWEEP_TRACE) console.error(`t=${t} A ${sig(looks.get(d.A))} B ${sig(looks.get(d.B))} keys ${keys.map(([e, k]) => `${e.name}${k}`).join(',')}${looks.get(d.A).party ? ` partyA ${JSON.stringify(looks.get(d.A).party)}` : ''}`);
      if (process.env.COOP_SWEEP_TRACE === '3' && t % 180 === 0) for (const e of [d.A, d.B]) if (!(await look(e)).overworld) console.error(`  ${e.name} battle ${await battleMons(e)} flags ${(await e.r32(A.gBattleTypeFlags)).toString(16)} execflags ${(await e.r32(sym('gBattleControllerExecFlags'))).toString(16)} ctl ${(await Promise.all([0, 1, 2, 3].map((i) => e.r32(sym('gBattlerControllerFuncs') + 4 * i)))).map((v) => v.toString(16)).join(',')} com ${(await Promise.all([0, 1, 2, 3].map((i) => e.r8(sym('gBattleCommunication') + i)))).join(',')} cursor action ${await e.r8(sym('gActionSelectionCursor'))} move ${await e.r8(sym('gMoveSelectionCursor'))} moves ${(await Promise.all([0, 1, 2, 3].map((i) => e.r16(sym('gBattleMons') + 0x0C + 2 * i)))).join(',')} text "${battleText(await e.rr(sym('gDisplayedStringBattle'), 120))}" pp0 ${[...(await e.rr(BATTLE_MONS + 0x24, 4))].join(',')} moves1 ${(await Promise.all([0, 1, 2, 3].map((i) => e.r16(sym('gBattleMons') + BATTLE_MON_BYTES + 0x0C + 2 * i)))).join(',')} pp1 ${[...(await e.rr(BATTLE_MONS + BATTLE_MON_BYTES + 0x24, 4))].join(',')} types1 ${[...(await e.rr(BATTLE_MONS + BATTLE_MON_BYTES + 0x21, 2))].join(',')}`);
      // COOP_SWEEP_TRACE=5: in a battle, each new battle message and the player's lead's battle copy (level, ability,
      // OT id, stat stages) and the payload flag, so a lead that never hurts its opponent shows why
      if (process.env.COOP_SWEEP_TRACE === '5') for (const e of [d.A, d.B]) {
        const x = st.get(e), m = BATTLE_MONS;
        const txt = battleText(await e.rr(sym('gDisplayedStringBattle'), 120));
        const sb1 = await e.r32(A.gSaveBlock1Ptr), fl = plan.payload?.kind === 'flag' ? ((await e.r8(flagAddr(sb1, plan.payload.id))) >> (plan.payload.id & 7)) & 1 : '-';
        const line = looks.get(e).cb2 === (A.BattleMainCB2 | 1)
          ? `lv ${await e.r8(m + (K.BM_LEVEL ?? 0x2a))} ab ${await e.r8(m + 0x20)} ot ${(await e.r32(m + 0x54)).toString(16)} stages ${[...(await e.rr(m + BM.stages, 8))].join(',')}${PLACE.obeyCap ? await (async () => { const c = await obeyCapOf(e); return ` obey n ${c.n} clear ${c.clear} off ${c.off.map((f) => f.toString(16)).join('+') || '-'} cap ${c.level} bt ${(await e.r32(A.gBattleTypeFlags)).toString(16)}`; })() : ''} | ${txt}`
          : `overworld flag ${fl}`;
        if (line !== x.probe) { x.probe = line; console.error(`probe t=${t} ${e.name} ${line}`); }
      }
      if (process.env.COOP_SWEEP_SHOTS && t % 1800 === 0) for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SWEEP_SHOTS}/${e.name}-${String(t).padStart(5, '0')}.png`);
      if (process.env.COOP_SWEEP_TRACE === '2') for (const e of [d.A, d.B]) console.error(`  ${e.name} ` + await e.lua(`local s = coop.client.screen; local ks = {}; for k, v in pairs(s.adv) do ks[#ks + 1] = k end; return string.format('adv[%s] holding %s last %s inj %d shared %s mode %s pr %s', table.concat(ks, ' '), tostring(s.holding), s.last and (s.last.key .. (s.last.ready and '!' or '')) or '-', s.inject, tostring(s.shared), s.mode, tostring(s:_printing()))`));
      if (walkers && !npcSeen) {
        nHist.push({ a: await actors(d.A, walkers), b: await actors(d.B, walkers), pa: await pos(d.A), pb: await pos(d.B), busyA: !looks.get(d.A).free && !(!menuClosed && d.A === otherE), busyB: !looks.get(d.B).free && !(!menuClosed && d.B === otherE) });
        if (nHist.some((h) => h.busyA) && nHist.some((h) => h.busyB) && !(await lsWait(d.A)) && !(await lsWait(d.B))) {
          const fmt = (v) => walkers.filter((l) => v[l]).map((l) => `${l}(${v[l].x},${v[l].y})/${v[l].d}`).join(' ');
          npcSeen = { codes: npcDiff(nHist, { asker: order.first === 'B' ? 'B' : 'A', face: order.first !== 'both' }), detail: `A ${fmt(nHist[nHist.length - 1].a)} B ${fmt(nHist[nHist.length - 1].b)} after ${nHist.length} ticks, A busy from ${nHist.findIndex((h) => h.busyA)} B from ${nHist.findIndex((h) => h.busyB)}` };
        }
      }
      if (walkers && process.env.COOP_SWEEP_NPC === '2') {
        const fmt = (v) => walkers.filter((l) => v[l]).map((l) => `${l}(${v[l].x},${v[l].y})/${v[l].d}`).join(' ');
        const ls = (e) => e.lua('local c = coop.client; local bz = {}; for l, b in pairs(c.npcs.busy) do bz[#bz + 1] = l .. ":" .. tostring(b.dir) end; return string.format("out %s in %s scene %s drv %s host %s nt %d busy %s", c.ls_out and c.ls_out.state or "-", c.ls_in and tostring(c.ls_in.state) or "-", tostring(c.scene ~= nil), tostring(next(c.npcs.driven) ~= nil), tostring(c.is_host), c.npcs.stats.nt or 0, table.concat(bz, ","))');
        // raw object fields of each walker (flags, movement type, facing byte, movement action): why a busy hold does not turn it
        const raw = async (e) => { const b = await e.rr(A.gObjectEvents, 16 * 0x24), o = []; for (let i = 0; i < 16; i++) { const q = b.subarray(i * 0x24, (i + 1) * 0x24); if ((q[0] & 1) && walkers.includes(q[8])) o.push(`${q[8]}:f${q.readUInt32LE(0).toString(16)} mt${q[6]} d${q[0x18].toString(16)} a${q[0x1c]}`); } return o.join(' '); };
        console.error(`npc t=${t} A ${fmt(await actors(d.A, walkers))} [${looks.get(d.A).free ? 'free' : 'busy'} ${await ls(d.A)}] {${await raw(d.A)}} B ${fmt(await actors(d.B, walkers))} [${looks.get(d.B).free ? 'free' : 'busy'} ${await ls(d.B)}] {${await raw(d.B)}}`);
      }
      if (keys.length) await tap(d, keys); else await d.step(TICK);
      t += TICK;
      if (d.A.crashed || d.B.crashed) {
        // what the core was doing: the jump target mGBA logged and the registers at the stop (the first lines of the diagnosis)
        const dead = d.A.crashed ? d.A : d.B;
        const regs = await Promise.race([dead.lua('local r = {} for _, n in ipairs({"pc","lr","sp","r0","r1","r2","r3","r4"}) do r[#r + 1] = n .. "=" .. string.format("%08x", emu:readRegister(n)) end return table.concat(r, " ")'), new Promise((res) => setTimeout(() => res('regs unavailable'), 5000))]).catch(() => 'regs unavailable');
        return { status: 'fail', code: `GAME_CRASH:${d.A.crashed ? 'A' : 'B'}`, detail: `the core jumped to an invalid address: ${(dead.logs.findLast((l) => /Jumped/.test(l)) ?? dead.logs.at(-1) ?? '').replace(/^.*\] /, '')}; ${regs}`, frames: t, secs: secs() };
      }
      // stuck: the same few screens for STUCK_FRAMES while the bot pressed
      // (declared only when every player without control is stuck: one waiting for the other's long scene is not)
      const stuckNow = (e) => { const h = st.get(e).hist.slice(-(st.get(e).kp ?? keep)); return h.length >= (st.get(e).kp ?? keep) && new Set(h).size <= 8; };
      for (const [e, o] of [[d.A, d.B], [d.B, d.A]]) {
        const s = looks.get(e), so = looks.get(o);
        if (!s.free && s.overworld && so.cb2 === (A.BattleMainCB2 | 1) && !stuckNow(o)) { st.get(e).hist = []; st.get(e).histPc = []; }
      }
      const busy = [d.A, d.B].filter((e) => !looks.get(e).free && !(!menuClosed && e === otherE));
      if (busy.length && busy.every(stuckNow)) result = { code: `${stuckCode(looks.get(busy[0]), st.get(busy[0]).histPc.slice(-(st.get(busy[0]).kp ?? keep)))}:${busy[0].name}` };
      // over: both free for QUIET frames, and (everyone has the outcome, or nobody can act any more)
      const quiet = (e) => looks.get(e).free && t - st.get(e).lastBusy >= QUIET && menuClosed;
      if (!result && quiet(d.A) && quiet(d.B)) {
        const anyBusy = st.get(d.A).everBusy || st.get(d.B).everBusy;
        const outcome = plan.payload ? (!expects(d.A) || (await hasOutcome(d.A, plan, before, st.get(d.A)))) && (!expects(d.B) || (await hasOutcome(d.B, plan, before, st.get(d.B)))) : anyBusy;
        const canAct = [d.A, d.B].some((e) => { const m = stand.get(e); return m && m.act && !m.far && st.get(e).acts < MAX_ACTS; });
        const waited = [d.A, d.B].every((e) => t - st.get(e).lastAct >= REACT_AFTER);
        if (outcome || (!canAct && waited)) { doneAt = t; break; }
      }
    }
    lap('played');
    const frames = t;
    const errs = [...luaErrors(d.A, fromA).map((l) => `A: ${l}`), ...luaErrors(d.B, fromB).map((l) => `B: ${l}`)];
    const codes = [];
    if (errs.length) codes.push('LUA_ERROR');
    if (result) codes.push(result.code);
    else if (doneAt === null) codes.push('CTRL_TIMEOUT:budget');
    const evAny = st.get(d.A).everBusy || st.get(d.B).everBusy;
    // settle, then compare
    await d.step(300 + (net ? 120 : 0));
    let diff = [];
    for (let i = 0; i < 12; i++) {
      diff = sharedDiff(g, await story(d.A), await story(d.B));
      if (!diff.length) break;
      await d.step(60);
    }
    for (const c of diff.slice(0, 3)) codes.push(c);
    // SIL1: a pair battle the product cancelled (stuck, lost link) restores both games, so the flags agree and the row used to
    // pass; a story battle cancelled is never a pass (rr41 0x090497f4@3.9 hid a frozen slave screen this way)
    for (const [e, from] of [[d.A, fromA], [d.B, fromB]]) {
      if (e.logs.slice(from).some((l) => msgAny(['note.pair_cancelled'], ['pair battle cancelled']).test(l))) codes.push(`PAIR_CANCELLED:${e.name}`);
    }
    if (npcSeen) for (const c of npcSeen.codes) codes.push(c);
    if (process.env.COOP_DRAWN) {
      for (const e of [d.A, d.B]) {
        const ds = await drawnStats(e);
        const head = `${row.label} ${order.id}@${netKey} ${e.name} frames ${ds.frames} same ${ds.same} nofree ${ds.nofree} offmap ${ds.offmap} nowalk ${ds.nowalk} jump ${ds.jump} maps ${ds.maps}`;
        appendFileSync(process.env.COOP_DRAWN, `${head}\n${ds.lines.map((l) => `  ${l}`).join('\n')}${ds.lines.length ? '\n' : ''}`);
      }
    }
    if (check) for (const c of await check({ d, fromA, fromB, busy: { A: st.get(d.A).everBusy, B: st.get(d.B).everBusy } })) codes.push(c);
    const [sa, sb] = [await story(d.A), await story(d.B)];
    if (svc) {
      // Each player's own game. Whoever acted is healed; whoever did not keeps its HP; a far partner is still far
      const acted = (e) => order.first === 'both' || e === firstE;
      for (const e of [d.A, d.B]) {
        const hp = await e.r16(PLAYER_PARTY + 86), max = await e.r16(PLAYER_PARTY + 88);
        if (acted(e) && hp !== max) codes.push(`SERVICE_NOT_HEALED:${e.name}`);
        if (!acted(e) && hp === max) codes.push(`SERVICE_HEALED_PARTNER:${e.name}`);
      }
      if (order.partner === 'far') {
        const q = await pos(otherE);
        if (q && q.group === grp && q.map === mp) codes.push('SERVICE_PULLED_PARTNER');
      }
      const lock = [...d.A.logs.slice(fromA), ...d.B.logs.slice(fromB)].filter((l) => msgAny(['note.wait_partner'], ['lock-step', 'invite'], 'i').test(l)).length;
      if (lock) codes.push(`SERVICE_LOCKSTEP:${lock}`);
    }
    if (plan.payload) {
      for (const [name, s, e] of [['A', sa, d.A], ['B', sb, d.B]]) if (expects(e) && !st.get(e).seen && !gotPayload(s, plan.payload, before)) codes.push(`NO_OUTCOME:${name}:${plan.payload.kind}${plan.payload.id}`);
    }
    const anyPayload = plan.payload && ([sa, sb].some((s) => gotPayload(s, plan.payload, before)) || st.get(d.A).seen || st.get(d.B).seen);
    if (!evAny && !anyPayload && !codes.some((c) => /^(LUA_ERROR|FLAG_DIFF|VAR_DIFF)/.test(c))) {
      return { status: 'skip', code: 'NOT_STARTED', detail: '', frames, secs: secs() };
    }
    lap('settled');
    // after (optional): async ({ d, codes, doneAt }) => codes[], run once the row has played (codes so far, doneAt = frame the row ended or null), on the same connected pair (the credits chain saves, resets and continues there)
    if (after) for (const c of await after({ d, codes, doneAt })) codes.push(c);
    // the menu cases: what each bot answered and what the players were told (the evidence that the answers did differ)
    let menus = '';
    if (order.b) {
      const told = (re) => [...d.A.logs.slice(fromA), ...d.B.logs.slice(fromB)].filter((l) => re.test(l)).length;
      menus = `answers A [${bots.get(d.A).given}] B [${bots.get(d.B).given}] told agree ${told(/must both answer the same/)} host ${told(/answer counts/)} wait ${told(/^Waiting for Player \d\.\.\.$/)}`;
    }
    let sib = '';
    if (mixed) {
      const gA = await d.A.r8((await d.A.r32(sym('gSaveBlock2Ptr'))) + 8), gB = await d.B.r8((await d.B.r32(sym('gSaveBlock2Ptr'))) + 8);
      const nA = await d.A.lua('return sib_boxes and sib_boxes.n or -1'), nB = await d.B.lua('return sib_boxes and sib_boxes.n or -1');
      sib = `genders A${gA} B${gB} boxes A ${nA} B ${nB}`;
      if (process.env.COOP_SWEEP_TRACE) for (const e of [d.A, d.B]) console.error(`  ${e.name} boxes ${await e.lua('return table.concat(sib_boxes.list, " ")')} | now ${await e.lua('local w = coop.client.screen:_wait(); return w and (w.kind .. " " .. tostring(w.ready) .. " " .. w.base) or "none"')} | hold ${await e.lua('return tostring(coop.client.screen.hold ~= nil)')}`);
    }
    const detail = [errs[0], npcSeen && (npcSeen.codes.length || process.env.COOP_SWEEP_NPC) ? `npc ${npcSeen.detail}` : '', doneAt === null ? `A ${sig(await look(d.A))} B ${sig(await look(d.B))}` : '', menus, sib].filter(Boolean).join(' ');
    return { status: codes.length ? 'fail' : 'pass', code: codes.length ? codes.join(',') : 'ok', detail, frames, secs: secs() };
  } finally {
    if (process.env.COOP_SWEEP_TRACE) for (const [e, from] of [[d.A, fromA], [d.B, fromB]]) console.error(`--- ${e.name} log\n${e.logs.slice(from).join('\n')}`);
    if (process.env.COOP_SWEEP_WARPWATCH) for (const e of [d.A, d.B]) console.error(`--- ${e.name} warps\n${await e.lua(warpWatchDump).catch((x) => String(x))}`);
    if (process.env.COOP_SWEEP_FLAGWATCH) for (const e of [d.A, d.B]) console.error(`--- ${e.name} flag ${process.env.COOP_SWEEP_FLAGWATCH}\n${await e.lua(flagWatchDump).catch((x) => String(x))}`);
    if (laps.length) console.error(`  timing ${laps.join(' | ')}`);
    await d.close();
  }
}

// The functions of the active tasks of a game (gTasks: 16 entries of 0x28 bytes, the function pointer first, byte 4 = in use)
async function taskFuncs(e) {
  const t = await e.rr(sym('gTasks'), 16 * 0x28), out = new Set();
  for (let i = 0; i < 16; i++) if (t[i * 0x28 + 4]) out.add((t[i * 0x28] | t[i * 0x28 + 1] << 8 | t[i * 0x28 + 2] << 16 | t[i * 0x28 + 3] << 24) >>> 0);
  return out;
}
