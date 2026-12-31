#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The walked co-op playthrough of Emerald up to the Stone Badge: harness/walkthrough.mjs's method (a new game paired from
// power-on, key presses only, both games checked after every leg, the joint save and the reunion) on Emerald's story. A leg
// is a goal read from the game's own progress (vars and flags), so a lost battle only sends the players back to walk again.
//
//   node harness/walkthrough-emerald.mjs [--seed N] [--until LEG] [--from LEG] [--story ask] [--dir NAME]
//
// Without WALK_HELP=1 the run is by keys alone: every write into the games is refused (lib/keys-only.mjs) and --from takes
// only states that carry an unbroken chain of legs back to the new game. --dir keys keeps its states in emerald-keys.
//
// --story ask (or WALK_STORY=ask) sets story_follow to "ask": the asked player stands, reads the question for a time
// of their own (2 to 6 seconds, or WALK_ANSWER frames) and says Go (the portal's button), and whoever walks taps B now and then.
// A question that leaves the screen before it is answered is reported.
import { mkdirSync, writeFileSync, appendFileSync, existsSync, copyFileSync } from 'node:fs';
import { join } from 'node:path';
import { execSync } from 'node:child_process';
import { lineCuts } from './lib/walk-cuts.mjs';
import { GIRL_LUA, introKey } from './lib/walk-girl.mjs';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const DIR = arg('dir', null), SEED = Number(arg('seed', 1)), UNTIL = arg('until', 'reunion'), FROM = arg('from', null);
const STORY = arg('story', process.env.WALK_STORY ?? null), ANSWER = process.env.WALK_ANSWER ? Number(process.env.WALK_ANSWER) : null;
if (process.env.COOP_NET) process.env.COOP_NET_SEED = String(SEED);
process.env.COOP_BENCH_DIALOGUE = 'default';

const { Duo } = await import('./lib/duo.mjs');
const { setRule } = await import('./lib/game.mjs');
const { KEY, LOCAL, ownJob } = await import('./lib/emu.mjs');
const { A, bagAll, bagCount, pos, posStr, varGet, partyMon, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM, cb2: screen } = await import('./lib/game.mjs');
const { K, sym, romSymOr, REC, FAMILY } = await import('./lib/addr.mjs');
const { readWorld, findPath, occupied, talkSpots, isGrass, DIRS } = await import('./lib/nav.mjs');
const { faint, faintTag, meet } = await import('./lib/faint.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { MoveMemory, REQUEST, strength, offered, POWER } = await import('./lib/walk-moves.mjs');
const { sharedStory, sharedLua, diffList } = await import('./lib/continue-bench.mjs');
const { yesno } = await import('./scenarios/frlg-starters-pick.mjs');
const { joint, saveFromMenu, synced } = await import('./scenarios/joint-save.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');
const league = await import('./lib/walk-league-emerald.mjs');
const { waterMoves, CUT_TREE, SMASH_ROCK } = await import('./lib/walk-water.mjs');
const { partyMoves, throwBall, bagIds, chooseHalf, replaceFallen, useItem, useCandy, buyAt } = await import('./lib/walk-menus.mjs');
const { pickItem, pickCure, STATUS, ITEM } = await import('./lib/walk-items.mjs');
const { stock } = await import('./lib/walk-field.mjs');
const { solve: solveGates, tilesOf, refuge } = await import('./lib/walk-gates.mjs');
const { solveBelts, beltKey } = await import('./lib/walk-belts.mjs');
const { solveBoulders, BOULDER } = await import('./lib/walk-boulders.mjs');

const { sealGames, markLeg, chainOf, oneNameEach } = await import('./lib/keys-only.mjs');
const { CANDY } = await import('./lib/walk-field.mjs');
const { learnKey, menuAsk, moveTable } = await import('./lib/walk-team.mjs');

if (FAMILY !== 'emerald') throw new Error(`this walk is Emerald's, not ${REC.id}'s`);

const TICK = 8, LOCK_LIMIT = Number(process.env.WALK_LOCK_S ?? 30) * 60, WAIT = 20 * 60, STANDSTILL = 30 * 60;
// a branched walk (lib/branch-steps.mjs) writes where walk-steps.mjs reads and starts from the folder --start names
const BASE = join(LOCAL, 'walk', process.env.WALK_BRANCH ? DIR : `emerald-${DIR ?? `seed${SEED}`}${process.env.COOP_NET ? '-net' : ''}${STORY ? `-${STORY}` : ''}`);
const START = arg('start', null) ? join(LOCAL, 'walk', arg('start', null)) : BASE;
const BRANCH = /^steps?:/.test(process.env.WALK_BRANCH ?? '') ? (await import('./lib/branch-steps.mjs')).stepsBranch(process.env.WALK_BRANCH) : null;
const OUT = BASE + faintTag;
mkdirSync(OUT, { recursive: true });
const world = readWorld(loadGame(REC.id), 'emerald');
// The walk has no bicycle, and the two gatehouses of the Cycling Road push a walker back at (7,4): a wall to the route finder.
// Without this it goes that way (the road has no grass, so it is cheaper than Route 110 on foot) and walks into the push for ever
for (const gate of ['29.11', '29.12']) { const m = world.maps.get(gate); m.col[4 * m.w + 7] = 1; }
league.patchMaps(world);
const FOLLOWERS = [0xf0, 0xf3];
const badLine = lineCuts(SEED); // WALK_CUTS
let rnd = SEED * 2654435761 >>> 0;
const random = () => { rnd = (rnd + 0x6D2B79F5) >>> 0; let t = Math.imul(rnd ^ (rnd >>> 15), 1 | rnd); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const sharedOrNull = (name) => { try { return sym(name); } catch { return null; } };
const CHOOSE_MOVE = sharedOrNull('HandleInputChooseMove'), MOVE_CURSOR = sharedOrNull('gMoveSelectionCursor');
const CHOOSE_ACTION = sharedOrNull('HandleInputChooseAction#1'), BATTLE_FLAGS = sharedOrNull('gBattleTypeFlags');
const LOST = 2; // gBattleOutcome
const BATTLERS = sym('gBattlersCount'), TARGET = sym('gMultiUsePlayerCursor'), GRID = sym('gBackupMapLayout'), TYPES = 0x21, LAST_HEAL = 0x1C; // offsets inside BattlePokemon and SaveBlock1 (pret)
const CONTROLLERS = sym('gBattlerControllerFuncs'), BUFFER_A = sym('gBattleBufferA'), MONS = sym('gBattleMons'), STRVAR4 = sym('gStringVar4'), BATTLE_TEXT = sharedOrNull('gDisplayedStringBattle');
const thumb = (n) => { const v = romSymOr(n); return v === null ? null : (v | 1); };
const CLOCK = [thumb('CB2_StartWallClock'), thumb('CB2_WallClock')], CHOOSER = thumb('CB2_StarterChoose');
// The attacks the walk presses: the move and the foe worth most by type (lib/walk-moves.mjs); with no foe known, the first of
// these. A fixed order and the target the menu opens on had both players at one foe until the rival's Combusken won
const ATTACKS = [24, 341, 71, 72, 55, 145, 1, 33, 10, 64, 52, 98, 189, 57, 127, 70, 249];
const PARTY_SCREEN = sym('CB2_UpdatePartyMenu') | 1;
const SCRIPT_PTR = A.sGlobalScriptContext + 8;
const MULTI = sym('Task_HandleMultichoiceInput'), MENU_CURSOR = sym('sMenu#3') + 2;
// the only Lua of the walk's own, all reads (a run by keys refuses any other: lib/keys-only.mjs)
const GATE_LUA = 'local c = coop.client return ("real_gate %s free %s in_room %s remote %s"):format(tostring(c.real_gate), tostring(c.free), tostring(c.in_room), c.remote and (c.remote.group .. "." .. c.remote.map .. " " .. c.remote.x .. "," .. c.remote.y) or "nil")';
const MOD_LUA = 'local c = coop.client return ("free %s gate %s remote %s"):format(tostring(c.free), tostring(c.real_gate), c.remote and (c.remote.x) and (c.remote.x .. "," .. c.remote.y) or "nil")';
const MONEY_LUA = 'return tostring(coop.client.save:money())';
const INTRO_LUA = `local s = coop.client.screen; local l = s.last
  local pp = {}; for k, v in pairs(s.pp) do pp[#pp + 1] = k .. "=" .. (v[0] and "r0" or "-") end
  return ("mine %s sent %s waiting %s theirs [%s] adv %s mode %s stage %s step %x page %s ready %s partner %s hold %s named %s together %s shared %s passedkeys %d"):format(tostring(s.mine and s.mine.key), tostring(s.mine and s.mine.sent), tostring(s.waiting), table.concat(pp, ","), tostring(next(s.adv)), tostring(s.mode), tostring(s.stage), s:speech_step() or 0, tostring(l and l.key), tostring(l and l.ready), tostring(s.peer), tostring(s.hold ~= nil), tostring(s.named), tostring(s.together), tostring(s.shared), (function() local n = 0; for _ in pairs(s.passed) do n = n + 1 end; return n end)())`;
const HELP = league.HELP;
const decode = (b) => {
  let s = '';
  for (const c of b) {
    if (c === 0xff) break;
    s += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0 || c === 0xfe || c === 0xfa || c === 0xfb ? ' ' : c === 0xad ? '.' : c === 0xb8 ? ',' : '';
  }
  return s;
};

// vars and flags of pret's include/constants (reference), as numbers of the game's story, not addresses
const VARS = { TOWN: 0x4050, R101: 0x4060, LAB: 0x4084, RIVAL: 0x408D, PGYM: 0x4085, WOODS: 0x4098, CITY: 0x405A };
const FLAGS = { clock: 0x51, birch: 0x52, dex: 0x861, shoes: 0x8C0, badge: 0x867,
  stolen: 0x8E, goods: 0x8F, returned: 0x90, sailed: 0x93, letter: 0xBD, badge2: 0x868,
  dock: 0x94, delivered: 0x95, wally: 0xBE, badge3: 0x869, ...league.FLAGS };
Object.assign(VARS, league.VARS);

async function look(e) {
  const p = await pos(e), ow = await inOverworld(e);
  const s = { ow, p, map: p ? `${p.group}.${p.map}` : null, x: p?.x, y: p?.y, cb2: await e.r32(A.gMain + 4) };
  // Status 2 is no script; 1 is a script left waiting, which is how the game leaves a Rock Smash encounter: with the controls
  // unlocked the player is free until another script replaces it
  s.free = ow && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) !== 0;
  const vars = {};
  s.v = (n) => vars[n] ?? 0; s.f = () => false; s.level = 0;
  if (!p) return s;
  s.count = await e.r8(PLAYER_PARTY_COUNT);
  if (s.count >= 1 && s.count <= 6) {
    const m = await partyMon(e, 0), b = await e.rr(PLAYER_PARTY + 86, 4);
    s.lead = { species: m.species, level: m.level, hp: b.readUInt16LE(0), maxHp: b.readUInt16LE(2) };
    s.level = m.level;
  }
  for (const [n, id] of Object.entries(VARS)) vars[n] = await varGet(e, id - 0x4000);
  const bits = await flagBits(e);
  s.f = (n) => bits(FLAGS[n]);
  s.flag = bits;
  const heal = await e.rr((await e.r32(A.gSaveBlock1Ptr)) + LAST_HEAL, 2);
  s.heal = `${heal[0]}.${heal[1]}`;
  s.live = (await objects(e)).live;
  return s;
}

const onMap = (map) => ({ id: `map:${map}`, walk: (t) => t.map === map });
const tile = (map, x, y) => ({ id: `tile:${map}:${x},${y}`, walk: (t) => t.map === map && t.x === x && t.y === y });
// the truck's way out is three tiles deep; the partner may stand on any of them, so whichever is free does
const TRUCK_EXIT = { id: 'push:25.40:exit', spots: [2, 1, 3].map((y) => ({ map: '25.40', x: 4, y, dir: 'RIGHT', push: true })) };
const spot = (map, x, y, dir) => ({ id: `spot:${map}:${x},${y}`, spots: [{ map, x, y, dir }] });
// in front of an object, where it stands now if it is on screen
function talk(s, map, lid) {
  if (s.map !== map) return onMap(map);
  const o = s.live.find((t) => t.lid === lid) ?? world.maps.get(map).objects.find((t) => t.lid === lid);
  return { id: `talk:${map}:${lid}:${o.x},${o.y}`, spots: talkSpots(world, world.maps.get(map), o.x, o.y).map((t) => ({ ...t, map })) };
}
// In Mauville's gym a floor switch is a story moment: it gives way only with the partner within the "Together" radius (6 tiles).
// The player who joined keeps by the host until the host stands at Wattson, and the host waits for it
const spotsBy = (a, map = '10.0') => {
  const m = world.maps.get(map), spots = [];
  for (let y = a.y - 2; y <= a.y + 2; y++) for (let x = a.x - 2; x <= a.x + 2; x++) {
    const d = Math.abs(x - a.x) + Math.abs(y - a.y);
    if (d > 0 && d <= 2 && x >= 0 && y >= 0 && x < m.w && y < m.h) spots.push({ map, x, y });
  }
  return spots;
};
// The host, with the guest left more than the "Together" radius behind in the gym: it stands, and if the guest still does not
// arrive it walks back for it, as a person would, all the way: turning round at the edge of the radius it was one step back and
// one step on for half an hour, with the guest waiting for it at the door
function waitFor(ctx, s) {
  const b = ctx.me[1].pos;
  const dx = b ? Math.abs(b.x - s.x) : 0, dy = b ? Math.abs(b.y - s.y) : 0;
  if (s.map !== '10.0' || b?.map !== '10.0' || (ctx.left > 600 ? dx + dy <= 2 : Math.max(dx, dy) <= 6)) { ctx.left = 0; return null; }
  ctx.left = (ctx.left ?? 0) + 1;
  if (ctx.left <= 600) return { id: 'wait', spots: [{ map: '10.0', x: s.x, y: s.y }] };
  return { id: `back:${b.x},${b.y}`, spots: spotsBy(b) };
}
function keepBy(ctx, s) {
  const a = ctx.me[0].pos;
  if (s.map !== '10.0' || a?.map !== '10.0') return null;
  const o = world.maps.get('10.0').objects.find((t) => t.lid === 1);
  if (Math.abs(a.x - o.x) + Math.abs(a.y - o.y) <= 2) return null;
  return { id: `by:${a.x},${a.y}`, spots: spotsBy(a) };
}
const NURSES = ['2.2', '8.4', '11.5', '3.1', '9.11', '10.5'];
NURSES.push(...league.NURSES);
// over the counter, from in front of it
const nurseSpots = (map) => {
  const m = world.maps.get(map), o = m.objects.find((t) => t.lid === 1);
  return talkSpots(world, m, o.x, o.y).filter((t) => t.y > o.y).map((t) => ({ ...t, map }));
};
// a city's Center before what comes next: the team healed, and a lost battle comes back to this one (the last Center entered)
// (out of the door again, so that the counter is free for the other player)
// (and off the doorstep: the one who is done stands still, and in front of the door it shuts the partner out)
const doorstep = (s) => world.maps.get(s.map).warps.some((w) => w.x === s.x && w.y === s.y - 1);
const center = (id, map, city) => ({ id, frames: 60 * 60 * 10, heal: false, done: (c, k, s) => c.me[k].nursed === map && s.heal === city && s.map === city && !doorstep(s),
  want: (c, k, s) => (c.me[k].nursed !== map ? (s.map === map ? { id: `nurse:${map}`, spots: nurseSpots(map) } : onMap(map))
    : s.map === city && doorstep(s) ? { id: `aside:${city}`, spots: spotsBy(s, city).filter((t) => t.x !== s.x && t.y >= s.y) } : onMap(city)) });
async function healWant(ctx, me, s) {
  if (!s.lead) return null;
  if (s.lead.hp * 2 < s.lead.maxHp) me.healWanted = true;
  // (full of HP and out of attacks is not healed: that takes the nurse)
  if (s.lead.hp === s.lead.maxHp && !me.lowPP) me.healWanted = false;
  if (!me.healWanted || !s.f('dex')) return null;
  return { id: 'nurse', spots: NURSES.flatMap(nurseSpots) };
}
// the grass of a map nearest the player
const grass = (map) => (s) => (s.map === map ? { id: `grass:${map}`, grind: map } : onMap(map));
// in the field: A closes the request, then down to POKéNAV; inside it: down to MATCH CALL, call, hear it out, leave
const POKENAV_ROW = 3, LESSON = [null, null, 'DOWN', 'DOWN', 'A', null, 'A', null, 'A', null];
const DOWN = { '11.2': '11.1', '11.1': '11.0', '11.0': '0.3', '0.3': '0.19' };
const LEVEL = Number(process.env.WALK_LEVEL ?? 15);

const LEGS = [
  { id: 'truck', frames: 60 * 60 * 4, heal: false, done: (c, k, s) => s.map === '1.0', want: () => TRUCK_EXIT },
  { id: 'clock', frames: 60 * 60 * 8, heal: false, done: (c, k, s) => s.f('clock'), want: (c, k, s) => (s.map === '1.1' ? spot('1.1', 5, 2, 'UP') : onMap('1.1')) },
  { id: 'neighbour', frames: 60 * 60 * 10, heal: false, ahead: true, done: (c, k, s) => s.v('RIVAL') >= 3, want: (c, k, s) => (s.map === '1.3' ? talk(s, '1.3', 16) : onMap('1.3')) },
  { id: 'starters', frames: 60 * 60 * 14, heal: false, ahead: true, done: (c, k, s) => s.f('birch') && s.map === '1.4' && s.count >= 1,
    want: (c, k, s) => (s.f('birch') ? onMap('1.4') : s.v('R101') < 2 ? tile('0.16', s.map === '0.16' && s.y === 19 && s.x === 11 ? 10 : 11, 19) : talk(s, '0.16', 3)) },
  { id: 'rival', frames: 60 * 60 * 15, heal: false, ahead: true, done: (c, k, s) => s.v('LAB') >= 4, want: (c, k, s) => talk(s, '0.18', 2) },
  { id: 'pokedex', frames: 60 * 60 * 12, done: (c, k, s) => s.f('dex'), want: (c, k, s) => (s.map === '1.4' ? talk(s, '1.4', 2) : onMap('1.4')) },
  { id: 'shoes', frames: 60 * 60 * 6, done: (c, k, s) => s.f('shoes'), want: (c, k, s) => (s.map === '0.9' ? tile('0.9', 10, 9) : onMap('0.9')) },
  { id: 'petalburg', frames: 60 * 60 * 20, ahead: true, done: (c, k, s) => s.v('PGYM') >= 2, want: (c, k, s) => talk(s, '8.1', 1) },
  { id: 'woods', frames: 60 * 60 * 45, ahead: true, done: (c, k, s) => s.v('WOODS') >= 1 && s.map === '0.3',
    want: (c, k, s) => (s.v('WOODS') >= 1 ? onMap('0.3') : { id: 'researcher', walk: (t) => t.map === '24.11' && t.y === 23 && (t.x === 26 || t.x === 27) }) },
  { id: 'train', frames: 60 * 60 * 75, done: (c, k, s) => s.level >= LEVEL, want: (c, k, s) => grass('0.19')(s) },
  { id: 'gym', frames: 60 * 60 * 25, done: (c, k, s) => s.f('badge'), want: (c, k, s) => talk(s, '11.3', 1) },
  // the Devon Goods: stolen in Rustboro, taken back in Rusturf Tunnel, returned to Devon for Mr. Stone's letter
  { id: 'theft', frames: 60 * 60 * 12, done: (c, k, s) => s.f('stolen'), want: (c, k, s) => (s.map === '0.3' ? tile('0.3', 23, 22) : onMap('0.3')) },
  { id: 'tunnel', frames: 60 * 60 * 30, done: (c, k, s) => s.f('goods') && s.v('CITY') >= 4, want: (c, k, s) => talk(s, '24.4', 6) },
  { id: 'letter', frames: 60 * 60 * 25, ahead: true, done: (c, k, s) => s.f('returned') && s.v('CITY') >= 5,
    want: (c, k, s) => (s.map === '0.3' ? tile('0.3', 30, 10) : onMap('0.3')) },
  { id: 'boat', frames: 60 * 60 * 30, lesson: true, done: (c, k, s) => s.map === '0.11',
    // out of Devon Corp floor by floor: from the third floor the route finder sees no way to Mr. Briney's house in one go
    want: (c, k, s) => {
      // Route 104 is two halves joined only through Petalburg Woods, which the route finder is told one step at a time
      if (s.map === '0.19' && s.y < 30) return onMap('24.11');
      if (s.map === '24.11') return { id: 'south-exit', walk: (t) => t.map === '0.19' && t.y > 30 };
      return DOWN[s.map] ? onMap(DOWN[s.map]) : talk(s, '17.0', 1);
    } },
  // a battle lost in Granite Cave would lead back to Petalburg, over the sea, if Dewford's Center had not been entered
  center('dewford', '3.1', '0.11'),
  // no way back to the Center at half health: it is three floors away, and the walk went to and fro for the whole leg. A loss leads there too
  { id: 'steven', frames: 60 * 60 * 80, heal: false, done: (c, k, s) => s.f('letter'), want: (c, k, s) => talk(s, '24.10', 1) },
  { id: 'brawly', frames: 60 * 60 * 30, done: (c, k, s) => s.f('badge2'), want: (c, k, s) => talk(s, '3.3', 1) },
  // the third badge: Mr. Briney's boat to Slateport, the Devon Goods handed to Capt. Stern, Route 110 to Mauville, Wally, Wattson
  // the captain's menu at Dewford is PETALBURG, SLATEPORT, EXIT and opens on EXIT: A alone says no for ever
  { id: 'sail', frames: 60 * 60 * 20, pick: 1, done: (c, k, s) => s.map === '0.24', want: (c, k, s) => talk(s, '0.11', 2) },
  { id: 'dock', frames: 60 * 60 * 30, done: (c, k, s) => s.f('dock'), want: (c, k, s) => talk(s, '9.0', 1) },
  { id: 'museum', frames: 60 * 60 * 40, done: (c, k, s) => s.f('delivered'), want: (c, k, s) => talk(s, '9.8', 1) },
  center('slateport', '9.11', '0.1'),
  { id: 'route110', frames: 60 * 60 * 45, ahead: true, together: true, league: true, done: (c, k, s) => s.map === '0.2', want: (c, k, s) => onMap('0.2') },
  { id: 'wally', frames: 60 * 60 * 20, done: (c, k, s) => s.f('wally'), want: (c, k, s) => talk(s, '0.2', 6) },
  center('mauville', '10.5', '0.2'),
  { id: 'wattson', frames: 60 * 60 * 45, done: (c, k, s) => s.f('badge3'), want: (c, k, s) => (k === 1 ? keepBy(c, s) : waitFor(c, s)) || talk(s, '10.0', 1) },
];
// the entry under the cursor of the game's own multiple-choice menu while one is open, else null
async function multichoice(e) {
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) if ((b.readUInt32LE(i * 0x28) & ~1) === (MULTI & ~1) && b[i * 0x28 + 4]) return e.r8(MENU_CURSOR);
  return null;
}
async function objects(e) {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), mine = await e.r8(A.gPlayerAvatar + 5);
  const live = [];
  let facing = null;
  for (let i = 0; i < 16; i++) {
    const q = b.subarray(i * 0x24, (i + 1) * 0x24);
    if (i === mine) facing = [null, 'DOWN', 'UP', 'LEFT', 'RIGHT'][q[0x18] & 0x0f];
    else if (q[0] & 1 && !FOLLOWERS.includes(q[8])) live.push({ lid: q[8], map: `${q[10]}.${q[9]}`, x: q.readInt16LE(0x10) - 7, y: q.readInt16LE(0x12) - 7 });
  }
  return { facing, live };
}
async function flagBits(e) {
  const p = await e.r32(A.gSaveBlock1Ptr);
  const b = await e.rr(p + K.SB1_FLAGS, 0x130);
  return (id) => ((b[id >> 3] >> (id & 7)) & 1) === 1;
}
// Mauville's gym: barriers its four floor switches move. There the route finder reads the game's live grid and, with no way
// through, treads a switch other than the last one, as a player tries them
const SWITCHES = { '10.0': [[0, 15], [4, 12], [3, 9], [8, 9]] };
// (Sootopolis' too: while the two legendaries fight, rocks stand in the lake that the map of the ROM does not have)
const CHANGED = new Set(['0.7']);
async function liveGrid(e, m) {
  const head = await e.rr(GRID, 12), w = head.readInt32LE(0);
  const cells = await e.rr(head.readUInt32LE(8), 2 * w * (m.h + 2 * K.MAP_OFFSET));
  for (let y = 0; y < m.h; y++) for (let x = 0; x < m.w; x++) {
    m.col[y * m.w + x] = (cells.readUInt16LE(2 * ((y + K.MAP_OFFSET) * w + x + K.MAP_OFFSET)) >> 10) & 3;
  }
  return m.col.join('');
}
// Mossdeep's gym: the next key of the one plan through its belts (lib/walk-belts.mjs). Where the statues stand is read from
// the game: the objects' templates of the save block (pret include/global.h: 0xC70, 24 bytes each, x and y at 4 and 6)
async function beltStep(ctx, e, me, s, want) {
  const m = world.maps.get(s.map), block = await e.r32(A.gSaveBlock1Ptr);
  const raw = await e.rr(block + 0xC70, 24 * m.objects.length), bits = await flagBits(e);
  // what is on screen wins over the template: after a way out and back the two can differ, and the walk pushed on a statue
  const seen = new Map((await objects(e)).live.filter((o) => o.map === s.map).map((o) => [o.lid, o]));
  const all = m.objects.map((o, i) => ({ x: seen.get(o.lid)?.x ?? raw.readInt16LE(24 * i + 4), y: seen.get(o.lid)?.y ?? raw.readInt16LE(24 * i + 6), flag: o.flag }));
  const stand = all.filter((o) => !o.flag || !bits(o.flag));
  const here = beltKey(s, stand.map((o) => [o.x, o.y]));
  if (me.beltTo !== want.id || !me.belt?.has(here)) {
    if (me.beltFail === here + want.id) return null;
    const head = await e.rr(GRID, 12), w = head.readInt32LE(0);
    const cells = await e.rr(head.readUInt32LE(8), 2 * w * (m.h + 2 * K.MAP_OFFSET));
    const ids = Array.from({ length: m.w * m.h }, (_, i) => cells.readUInt16LE(2 * ((Math.floor(i / m.w) + K.MAP_OFFSET) * w + (i % m.w) + K.MAP_OFFSET)) & 0x3FF);
    const z = m.elev[s.y * m.w + s.x] ?? 0;
    const plan = solveBelts(world, { map: s.map, x: s.x, y: s.y, z: z === 15 ? 0 : z }, ids, stand, want.spots);
    console.log(`  [${ctx.leg}] ${e.name} at ${s.x},${s.y}: through the belts to ${want.id}: ${plan ? `${plan.length} steps` : 'no way'}`);
    if (!plan) { me.beltFail = here + want.id; return null; }
    me.beltTo = want.id;
    me.belt = new Map(plan);
  }
  return me.belt.get(here) ?? null;
}
// A player whose leg is over, with the partner about one tile of another map for long: a scene of the two holds them there (the
// story goes on only together, Rusturf's boulder), and nobody else would come. The answer walks to them, and is over once they
// move on. Kept until then: a Center's leg stops being over with the first step out of its town.
const FETCH = 40 * 60; // frames the partner stays there before that
const about = (p, q) => p.map === q.map && Math.abs(p.x - q.x) <= 2 && Math.abs(p.y - q.y) <= 2;
function fetch(ctx, k, s, done, used) {
  const me = ctx.me[k], them = ctx.me[1 - k], p = them.pos;
  if (!p || !them.stay || them.done || used - them.stay.since < FETCH) { me.fetching = false; return null; }
  if (!me.fetching) {
    if (!done || p.map === s.map) return null;
    me.fetching = true; me.path = null;
    console.log(`  ${k ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}): its own part is over and the partner waits at ${p.map} (${p.x},${p.y}), goes to them`);
  }
  return { id: `to the partner ${p.map} ${p.x},${p.y}`, spots: spotsBy(p, p.map) };
}

async function steer(ctx, k, e, s, want, fight) {
  const me = ctx.me[k];
  const spot = want.spots?.find((t) => t.map === s.map && t.x === s.x && t.y === s.y);
  const { facing, live } = await objects(e);
  if (spot && !spot.dir) { // a place to stand, facing no way in particular
    // the partner has been pushing against something for a while, right beside: this player may be standing in the only way
    const mate = ctx.me[1 - k], jam = mate.jam ?? 0;
    if (jam > 16 && mate.pos?.map === s.map && Math.abs(mate.pos.x - s.x) + Math.abs(mate.pos.y - s.y) === 1) {
      if (jam % 24 === 17 || !me.aside) me.aside = ['UP', 'DOWN', 'LEFT', 'RIGHT'][Math.floor(random() * 4)];
      return { key: jam % 24 >= 17 ? KEY[me.aside] : 0 };
    }
    return { key: 0 };
  }
  if (spot) {
    if (facing !== spot.dir || spot.push) return { key: KEY[spot.dir] };
    return { key: ctx.tick % 2 ? KEY.A : 0, arrived: true };
  }
  let goal = want.walk;
  if (want.spots) goal = (t) => want.spots.some((w) => w.map === t.map && w.x === t.x && w.y === t.y);
  // only on the leg's own map: the nearest grass may be next door, where the walk turns back at once
  const inGround = (t) => (want.box ? Math.abs(t.x - want.box.x) <= want.box.r && Math.abs(t.y - want.box.y) <= want.box.r
    : isGrass(world, world.maps.get(t.map), t.x, t.y));
  if (want.grind) goal = (t) => t.map === want.grind && inGround(t) && !(t.map === s.map && t.x === s.x && t.y === s.y);
  if (goal(s)) { me.jam = 0; return { key: 0, arrived: true }; }
  // Fortree's gym: the way through the rotating gates, from where this game's gates stand now (VAR_TEMP_0..3)
  if (want.gates) {
    const m = world.maps.get(s.map), o = [];
    for (let i = 0; i < 4; i++) { const v = await varGet(e, i); o.push(v & 3, (v >> 8) & 3); }
    const bits = await flagBits(e);
    // the partner's sprite (0xF1, 0xF2) stands a tile aside when both share one, and moves on: no wall to the gates' way
    const people = live.filter((t) => t.map === s.map && t.lid !== 0xf1 && t.lid !== 0xf2);
    const taken = occupied(m, { live: people, shown: (t) => !t.flag || !bits(t.flag) }).tiles;
    const path = solveGates(m, s, o, want.spots, taken);
    if (process.env.WALK_DEBUG && ctx.tick % 64 === 0) console.log(`  gates ${e.name} at ${s.x},${s.y} state ${o.join('')} to ${want.id}: ${path ? path.slice(0, 6).join() + ' of ' + path.length : 'NO WAY'}; taken ${[...taken].join(' ')}; live ${JSON.stringify(live.filter((t) => Math.abs(t.x - s.x) + Math.abs(t.y - s.y) < 4))}`);
    if (path?.length) {
      me.noPath = 0; me.path = null; me.gateStuck = 0;
      me.gateWay = tilesOf(s, path);
      const mate = ctx.me[1 - k], at = mate.pos?.map === s.map ? `${mate.pos.x},${mate.pos.y}` : null;
      // face to face in a passage of one tile: B goes back to a tile off A's way until A has gone by (A does if B has none)
      me.faced = at && me.gateWay[1] === at ? (me.faced ?? 0) + 1 : 0;
      if (at && mate.gateWay?.[0] === at && !(ctx.tick < me.yieldTo) && me.faced > (k ? 24 : 120)) me.yieldTo = ctx.tick + 60;
      if (ctx.tick < me.yieldTo && at && mate.gateWay?.[0] === at) {
        const back = refuge(m, s, o, mate.gateWay, taken);
        if (back) return { key: back.length ? KEY[back[0]] : 0 };
      }
      return { key: KEY[path[0]] };
    }
    me.gateStuck = (me.gateStuck ?? 0) + 1;
  }

  const here = `${s.map},${s.x},${s.y}`, id = want.grind ? 'grind' : want.id;
  me.jam = here === me.here ? (me.jam ?? 0) + 1 : 0;
  me.still = here === me.here ? me.still + 1 : 0;
  // whoever got out of the way stays there a moment, or the next step goes straight back: a partner standing on a warp has
  // that one tile to leave by
  if (me.asideFrom && me.asideFrom !== here) { if (ctx.tick - me.asideAt < 12) me.holdUntil = ctx.tick + 40; me.asideFrom = null; }
  if (ctx.tick < me.holdUntil) { me.here = here; me.path = null; return { key: 0 }; }
  // face to face in a corridor, each wanting the other's tile (a battle caught one on the exit of Steven's room): step aside at times
  const by = ctx.me[1 - k].pos;
  if (me.jam > 40 && by?.map === s.map && Math.abs(by.x - s.x) + Math.abs(by.y - s.y) === 1 && me.jam % 24 < 6) {
    if (me.jam % 24 === 0) me.aside = ['UP', 'DOWN', 'LEFT', 'RIGHT'][Math.floor(random() * 4)];
    me.path = null;
    me.asideFrom = here;
    me.asideAt = ctx.tick;
    return { key: KEY[me.aside ?? 'DOWN'] };
  }
  me.here = here;
  // no way through the gates as they stand: the route finder of the open world knows nothing of them and would search all of it
  if (want.gates) return { key: 0 };
  if (s.map === '14.0' && want.spots?.every((t) => t.map === s.map) && !want.spots.some((t) => t.x === s.x && t.y === s.y)) {
    const dir = await beltStep(ctx, e, me, s, want);
    if (dir) { me.path = null; return { key: KEY[dir] }; }
  }
  const gym = SWITCHES[s.map];
  if (gym) {
    const grid = await liveGrid(e, world.maps.get(s.map));
    if (grid !== me.grid) console.log(`  [${ctx.leg}] ${e.name} at ${s.x},${s.y}: the gym's barriers ${me.grid ? 'moved' : 'read'}; the partner's game ${ctx.me[1 - k].grid === undefined ? 'not read yet' : ctx.me[1 - k].grid === grid ? 'shows the same' : 'shows others'}`);
    if (me.grid && grid !== me.grid) me.last = gym.find(([x, y]) => Math.abs(x - s.x) + Math.abs(y - s.y) <= 1) ?? me.last;
    me.grid = grid;
    me.path = null;
  }
  let i = me.path && me.pathId === id && ctx.tick < me.replanAt ? me.path.findIndex((st) => st.from.map === s.map && st.from.x === s.x && st.from.y === s.y) : -1;
  // a tile a field move takes the player onto or clears: face it and press A, the game asks and the walk says yes
  const field = (st) => st && !st.push && (st.to.hm || (st.to.map === s.map && cleared(world.maps.get(s.map), st.to.x, st.to.y)));
  const can = await flagBits(e);
  const has = new Set((await partyMoves(e)).flat());
  const hm = (name) => has.has(league.MOVES[name]) && can(league.HM_FLAGS[name]);
  const cleared = (m, x, y) => m.objects.some((o) => o.x === x && o.y === y && (o.gfx === CUT_TREE && hm('cut') || o.gfx === SMASH_ROCK && hm('smash')) && (live.some((l) => l.lid === o.lid && m.key === s.map) || !o.flag || !can(o.flag)));
  if (me.still >= 6 && i >= 0 && !field(me.path[i])) { // something is in the way: keep off that tile for a while
    const t = me.path[i].to;
    me.avoid.set(`${t.map},${t.x},${t.y}`, ctx.tick + 60);
    me.still = 0;
    i = -1;
  }
  if (i >= 0 && !field(me.path[i]) && live.some((o) => o.x === me.path[i].to.x && o.y === me.path[i].to.y && me.path[i].to.map === s.map)) i = -1;
  if (i < 0) {
    if (CHANGED.has(s.map)) await liveGrid(e, world.maps.get(s.map));
    const shown = await flagBits(e), cache = new Map();
    const of = (mapKey) => {
      let v = cache.get(mapKey);
      if (!v) {
        v = occupied(world.maps.get(mapKey), { live: mapKey === s.map ? live.filter((o) => o.map === mapKey) : [], shown: (o) => !o.flag || !shown(o.flag) });
        const m = world.maps.get(mapKey);
        for (const t of [...v.tiles]) { const [x, y] = t.split(',').map(Number); if (cleared(m, x, y)) v.tiles.delete(t); }
        cache.set(mapKey, v);
      }
      return v;
    };
    const blocked = (m, x, y) => of(m).tiles.has(`${x},${y}`) || (me.avoid.get(`${m},${x},${y}`) ?? 0) > ctx.tick;
    const cost = (t) => (!fight && of(t.map).sight.has(`${t.x},${t.y}`) ? 40 : 0) + (!want.grind && isGrass(world, world.maps.get(t.map), t.x, t.y) ? 1 : 0)
      + (t.hm ? 8 : cleared(world.maps.get(t.map), t.x, t.y) ? 8 : 0);
    const extra = hm('surf') ? waterMoves({ surf: true, dive: hm('dive'), waterfall: hm('waterfall'), warps: league.DIVE_WARPS }) : undefined;
    const planned = Date.now();
    const m = world.maps.get(s.map), elev = m.elev[s.y * m.w + s.x] ?? 0;
    const start = { map: s.map, x: s.x, y: s.y, z: elev === 15 ? 0 : elev };
    // in the gym, a goal inside it is not reached by walking out and in again: that way never treads a switch
    const inside = gym && want.spots?.every((t) => t.map === s.map);
    // and it does not go over a switch by accident: that moves the barriers back (the one trodden last does nothing)
    const tread = (m, x, y) => inside && m === s.map && gym.some((sw) => sw !== me.last && sw[0] === x && sw[1] === y);
    // (the water moves do not ask who stands on their target: the shore beside a person is no way ashore)
    const way = (opts) => {
      const moves = extra && ((w, st, out) => {
        extra(w, st, out);
        for (let j = out.length - 1; opts.blocked && j >= 0; j--) if (opts.blocked(out[j].to.map, out[j].to.x, out[j].to.y)) out.splice(j, 1);
      });
      const p = findPath(world, start, goal, { extra: moves, ...opts });
      return inside && p?.some((st) => st.to.map !== s.map) ? null : p;
    };
    me.path = way({ blocked: (m, x, y) => blocked(m, x, y) || tread(m, x, y), cost });
    // nothing free: the other player may be in a narrow place. Plan through them before planning through anyone else, or
    // the way goes into somebody who never moves (a beaten trainer in a corridor of Mt. Moon)
    const mate = ctx.me[1 - k].pos;
    // (the partner's sprite, ids 0xF1 and 0xF2, is walked through, and stands a tile aside when both share one)
    const ghost = (m, x, y) => m === s.map && live.some((o) => (o.lid === 0xf1 || o.lid === 0xf2) && o.map === m && o.x === x && o.y === y);
    me.path ??= way({ blocked: (m, x, y) => tread(m, x, y) || blocked(m, x, y) && !(mate && m === mate.map && x === mate.x && y === mate.y) && !ghost(m, x, y), cost });
    if (!me.path && hm('strength')) me.path = boulderWay(s, start, goal, { live, shown, extra, cost, cleared, mate: k === 1 || me.jam > 20 ? mate : null });
    // somebody far off may be in the only way (a long walk crosses many maps): those here are still walked round
    if (!gym) me.path ??= way({ blocked: (m, x, y) => m === s.map && blocked(m, x, y), cost }) ?? way({ cost });
    if (!me.path && gym) {
      if (me.sw && me.sw[0] === s.x && me.sw[1] === s.y) { me.last = me.sw; me.sw = null; }
      // round the partner if it can be; through it when it stands in the only way (beside a beaten trainer who walked out of his place)
      const to = (sw) => steps(sw) ?? steps(sw, true);
      const steps = ([x, y], partner = false) => findPath(world, start, (t) => t.map === s.map && t.x === x && t.y === y, { blocked: (m, a, b) => blocked(m, a, b) && !(partner && ghost(m, a, b)) || (tread(m, a, b) && !(a === x && b === y)), cost });
      if (!me.sw || !to(me.sw)?.length) {
        const open = gym.filter((sw) => sw !== me.last && to(sw)?.length);
        me.sw = open[Math.floor(random() * open.length)] ?? null;
        if (me.sw) console.log(`  [${ctx.leg}] ${e.name}: no way to ${want.id}, to the switch at ${me.sw}`);
      }
      if (me.sw) me.path = to(me.sw);
      me.path ??= way({ cost });
    }
    me.pathId = id;
    // no way at all: the search is dear, so it is not made again at once
    if (Date.now() - planned > 2000) console.log(`  [${ctx.leg}] ${e.name}: planning to ${id} from ${here} took ${Math.round((Date.now() - planned) / 1000)} s, ${me.path ? me.path.length + ' steps' : 'no way'}`);
    me.replanAt = ctx.tick + (Date.now() - planned > 2000 ? 400 : 40);
    i = 0;
  }
  if (!me.path?.length) { me.noPath++; return { key: 0, noPath: true }; }
  me.noPath = 0;
  const step = me.path[i];
  // boulders move under the plan: it is made again after every move
  if (step.push || step.rocks) me.replanAt = ctx.tick;
  // Strength's boulder asks the first time on each map: face it and press A, then push by walking into it
  if (step.push) return { key: facing === step.dir && !can(league.STRENGTH_ON) ? (ctx.tick % 2 ? KEY.A : 0) : KEY[step.dir] };
  if (step.to.hm === 'dive' || step.to.hm === 'emerge') return { key: ctx.tick % 2 ? KEY[step.to.hm === 'dive' ? 'A' : 'B'] : 0 };
  if (field(step) && facing === step.dir) {
    // Rusturf Tunnel: the last rock starts a scene by itself (a map's frame script). Smashed with the partner far, Together
    // mode holds that scene and neither player can move again (notes: faults of the mod), so the walk waits for the partner
    const mate = ctx.me[1 - k].pos;
    if (s.map === '24.4' && !(mate?.map === s.map && Math.max(Math.abs(mate.x - s.x), Math.abs(mate.y - s.y)) <= 4)) { me.still = 0; return { key: 0 }; }
    return { key: ctx.tick % 2 ? KEY.A : 0 };
  }
  return { key: KEY[step.dir] };
}

// With no way past them: the way the finder sees without this map's boulders says where this map is left (or where to get to),
// and the boulders are then solved for that place, one push at a time
function boulderWay(s, start, goal, { live, shown, extra, cost, cleared, mate }) {
  const m = world.maps.get(s.map), own = m.objects.filter((o) => o.gfx === BOULDER);
  const rocks = own.map((o) => live.find((l) => l.lid === o.lid && l.map === s.map) ?? (o.flag && shown(o.flag) ? null : o)).filter(Boolean);
  if (!rocks.length) return null;
  // (without the partner's sprite, which is walked through: counted as a wall it can close the only way back)
  const others = occupied(m, { live: live.filter((o) => o.map === s.map && o.lid !== 0xf1 && o.lid !== 0xf2), shown: (o) => !o.flag || !shown(o.flag) }).tiles;
  for (const r of rocks) others.delete(`${r.x},${r.y}`);
  // what a field move clears is no wall either: the step onto it is faced and answered with A
  const clearable = new Set();
  for (const t of [...others]) { const [x, y] = t.split(',').map(Number); if (cleared(m, x, y)) { others.delete(t); clearable.add(t); } }
  const free = findPath(world, start, goal, { extra, cost });
  if (!free) return null;
  const out = free.findIndex((st) => st.to.map !== s.map);
  const end = out < 0 ? free.at(-1)?.to : free[out].to;
  if (!end) return null;
  const there = (t) => t.map === end.map && t.x === end.x && t.y === end.y;
  // two players on both sides of one boulder push it at each other for ever: B looks for a way that pushes nothing onto A (and
  // so does A when nothing has moved for a while); without one the plain way stands
  const solve = (held) => solveBoulders(world, start, rocks, there, { extra, clearable, held, blocked: (x, y) => others.has(`${x},${y}`) });
  const moves = (mate?.map === s.map && solve((x, y) => x === mate.x && y === mate.y)) || solve();
  if (!moves?.length) return null;
  // as path steps: only the first is taken before the next plan
  const first = moves[0], [dx, dy] = DIRS[first.dir] ?? [0, 0];
  return [{ dir: first.dir, push: first.push, rocks: true, from: start, to: { map: s.map, x: s.x + (first.push ? 0 : dx), y: s.y + (first.push ? 0 : dy), ...(first.hm ? { hm: first.hm } : {}) } }];
}

// the foes standing (battler and types), from the player's own battle or, for the game that joined (it fills gBattleMons in no
// pair battle: what it holds is an older battle's), from the host's: the same screen a player sees
async function foesOf(ctx, e, species) {
  for (const g of e === ctx.d.A ? [e] : [e, ctx.d.A]) {
    const b = await g.rr(MONS, 4 * BM.bytes), n = await g.r8(BATTLERS);
    const of = (j) => (j < n ? b.subarray(j * BM.bytes, (j + 1) * BM.bytes) : null);
    if (![0, 2].some((j) => of(j)?.readUInt16LE(BM.species) === species)) continue;
    const foes = [1, 3].map((at) => ({ at, f: of(at) })).filter(({ f }) => f?.readUInt16LE(BM.species) && f.readUInt16LE(BM.hp))
      .map(({ at, f }) => ({ at, types: [f[TYPES], f[TYPES + 1]] }));
    if (foes.length) return foes;
  }
  return [];
}
// battles.log: every message of the host's battle with each battler's species and HP, and every move the walk presses
const note = (line) => appendFileSync(join(OUT, 'battles.log'), `${line}\n`);
async function record(ctx, e) {
  if (BATTLE_TEXT === null) return;
  const b = await e.rr(MONS, 4 * BM.bytes);
  const line = `${decode(await e.rr(BATTLE_TEXT, 120))} | ${[0, 1, 2, 3].map((i) => `${b.readUInt16LE(i * BM.bytes + BM.species)}:${b.readUInt16LE(i * BM.bytes + BM.hp)}`).join(' ')}`;
  if (line !== ctx.said) note(ctx.said = line);
}

// A leg with `catch`: in A's wild battles a ball at the species wanted, and RUN from any other. null = fight as usual
const BALLS = [3, 4]; // Great Ball, Poke Ball
async function catching(ctx, e) {
  const k = e === ctx.d.A ? 0 : 1;
  if (!ctx.catch || ctx.me[k].pos.count >= 2 || (await e.r32(BATTLE_FLAGS)) & 8) return null;
  for (const i of [0, 2]) {
    if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
    const b = await e.rr(MONS, 4 * BM.bytes), n = await e.r8(BATTLERS);
    const foes = [1, 3].filter((at) => at < n && b.readUInt16LE(at * BM.bytes + BM.hp)).map((at) => b.readUInt16LE(at * BM.bytes + BM.species));
    const bag = await bagIds(e, 'balls'), ball = BALLS.find((id) => bag.includes(id));
    if (foes.some((f) => ctx.catch.includes(f))) {
      if (ball === undefined) throw new Stop(`${e.name}: no ball left for the Pokemon wanted`);
      console.log(`  [${ctx.leg}] ${e.name} throws ball ${ball} at species ${foes}`);
      await throwBall(ctx.d, e, i, ball);
      return 0;
    }
    const cur = await e.r8(sym('gActionSelectionCursor') + i);
    return !(cur & 1) ? KEY.RIGHT : !(cur & 2) ? KEY.DOWN : KEY.A;
  }
  return null;
}

// what the party has in HP, slot by slot, and what the bag holds: what pickItem chooses from
async function stockOf(e) {
  const party = [], n = Math.min(6, await e.r8(PLAYER_PARTY_COUNT));
  for (let i = 0; i < n; i++) { const b = await e.rr(PLAYER_PARTY + 100 * i + 80, 10); party.push({ status: b.readUInt32LE(0), hp: b.readUInt16LE(6), maxHp: b.readUInt16LE(8) }); }
  return { party, have: new Map((await bagAll(e)).map(([, id, count]) => [id, count])) };
}

// pickItem is shown HP alone: which statuses are worth an item is pickCure's call here, with its mask
const hpOnly = (party) => party.map(({ hp, maxHp }) => ({ hp, maxHp }));

// the battle's action menu: FIGHT BAG over POKeMON RUN
async function runAway(e) {
  for (let i = 0; i < 4; i++) {
    if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
    const cur = await e.r8(sym('gActionSelectionCursor') + i);
    return cur & 1 ? (cur & 2 ? KEY.A : KEY.DOWN) : KEY.RIGHT;
  }
  return null;
}
// the key that brings the action menu's cursor back to FIGHT, null once there (or with no such menu open)
async function toFight(e) {
  for (let i = 0; i < 4; i++) {
    if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
    const cur = await e.r8(sym('gActionSelectionCursor') + i);
    return cur & 1 ? KEY.LEFT : cur & 2 ? KEY.UP : null;
  }
  return null;
}
// Whom of one's own to revive now: a fallen one stronger than the one out (it comes back when that one falls), or the last
// of the bench when no other is left standing. The party screen has the one out first and its bench in places 2 and 3
async function raise(e, at, own) {
  const hp = async (slot) => { const b = await e.rr(PLAYER_PARTY + 100 * slot + 86, 4); return { slot, hp: b.readUInt16LE(0), maxHp: b.readUInt16LE(2) }; };
  const first = at < 3 ? 0 : 3, mine = [];
  for (let n = first; n < first + 3; n++) if (n !== at) { const m = await hp(n); if (m.maxHp) mine.push(m); }
  const best = mine.filter((m) => !m.hp).sort((a, b) => b.maxHp - a.maxHp)[0];
  if (!best || (best.maxHp <= own.maxHp && mine.some((m) => m.hp))) return null;
  return { item: ITEM.revive, slot: async () => {
    for (const n of [2, 3]) { const m = await hp(n); if (!m.hp && m.maxHp === best.maxHp) return n; }
    return 2;
  } };
}
// At the action menu of a trainer's battle: the one fighting is healed from the bag when low. Else the cursor goes back to
// FIGHT, where the last item left it on BAG
async function actionKey(ctx, e, me) {
  // a wild battle on a leg that only passes through: RUN (one player's choice counts for both), so that no PP, HP or time
  // goes on it before the leader
  // (training after a loss fights them, from FIGHT: with the cursor left on POKeMON, A opened the party and B closed it for ever)
  if (!((await e.r32(BATTLE_FLAGS)) & 8)) return ctx.flee && !me.target ? runAway(e) : toFight(e);
  for (let i = 0; i < 4; i++) {
    if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
    const { have } = await stockOf(e);
    // the one that fights is the first of the party screen, but in the memory of a shared battle the guest's three come after
    // the host's: its HP is read where the battler says. No revive here (the fallen wait for the field)
    const at = await e.r16(sym('gBattlerPartyIndexes') + 2 * i), b = await e.rr(PLAYER_PARTY + 100 * at + 80, 10);
    const own = { status: b.readUInt32LE(0), hp: b.readUInt16LE(6), maxHp: b.readUInt16LE(8) };
    // two medicines in a row at most, then an attack: a foe that takes most of the HP each turn was healed against for ever
    let pick = own.hp && (me.healRun ?? 0) < 2 ? pickItem(hpOnly([own]), have, ctx.healAt) ?? (ctx.cure ? pickCure([own], have, STATUS.lasting) : null) : null;
    // (but where the leg says so: one player's three all down while the pair wins and that player is put out of the League)
    if (!pick && ctx.revive && me.noRevive !== ctx.leg && own.hp && have.get(ITEM.revive)) pick = await raise(e, at, own);
    if (pick && me.noItem !== pick.item) {
      console.log(`  [${ctx.leg}] ${e.name}: item ${pick.item} in battle at ${own.hp}/${own.maxHp}`);
      if (await useItem(ctx.d, e, pick, i)) { ctx.items[pick.item] = (ctx.items[pick.item] ?? 0) + 1; me.healRun = (me.healRun ?? 0) + 1; }
      else if (pick.item === ITEM.revive) me.noRevive = ctx.leg;
      else me.noItem = pick.item;
      return 0;
    }
    const cur = await e.r8(sym('gActionSelectionCursor') + i);
    return cur & 1 ? KEY.LEFT : cur & 2 ? KEY.UP : null;
  }
  return null;
}

// A Rare Candy for the lead (WALK_CANDY=1); the questions of its new attacks are answered as in a battle
async function candy(d, e, me) {
  Object.assign(me, { asked: null, learned: null, refused: null, forget: null });
  const answer = async (said) => {
    const text = menuAsk(said);
    if (/make +room/.test(text) && !me.asked) me.asked = await screen(e);
    return !me.asked ? null : await learnKey(e, false, me, text) ?? (/stop +(learning|trying)/i.test(text) ? KEY.A : null);
  };
  const up = await useCandy(d, e, 0, { item: 68, answer, say: async () => decode(await e.rr(STRVAR4, 200)) });
  me.asked = me.forget = null;
  return up;
}

async function battleKey(ctx, e, inBattle, me) {
  if (ctx.tick % 2) return 0;
  if (inBattle) { const k = (await catching(ctx, e)) ?? (CHOOSE_ACTION === null ? null : await actionKey(ctx, e, me)); if (k !== null) return k; }
  // With two Pokemon the game offers a change after a foe falls, and shows the party: B leaves it, and where a fainted one
  // must be replaced (B does nothing there) the next one is sent out
  if (inBattle && (await screen(e)) === PARTY_SCREEN) {
    const pick = (await chooseHalf(e)) ?? (await replaceFallen(e));
    return pick ? KEY[pick] : [KEY.B, KEY.B, KEY.DOWN, KEY.A, KEY.A][(me.party = (me.party ?? 0) + 1) % 5];
  }
  if (inBattle && BATTLE_TEXT !== null) {
    const text = decode(await e.rr(BATTLE_TEXT, 120));
    const learning = await learnKey(e, false, me, text);
    if (learning !== null) return learning;
    // B turns the new move down; "stop learning?" then wants a yes, or the two questions go round for ever
    if (/stop +learning/i.test(text)) return KEY.A;
    if (/make +room|nickname|change +POK/i.test(text)) return KEY.B;
  }
  if (inBattle && CHOOSE_MOVE !== null && MOVE_CURSOR !== null) {
    const memory = (me.moves ??= new MoveMemory());
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_MOVE & ~1)) continue;
      // what the game was asked to choose from: the guest of a shared battle keeps gBattleMons empty
      const ask = offered(await e.rr(BUFFER_A + i * 0x200 + REQUEST.head, REQUEST.bytes));
      const text = BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '';
      const moves = memory.open(ask.moves, text);
      me.types = ask.types;
      await moveTable(e);
      if (moves.filter((m) => ATTACKS.includes(m.id) || strength(m.id, [], []) > 0).reduce((n, m) => n + m.pp, 0) < 8) me.healWanted = me.lowPP = true;
      const foes = await foesOf(ctx, e, ask.species);
      let best = null;
      for (const f of foes) {
        // the leg's spared moves (move -> the PP to keep) wait for a foe they hit twice as hard, while another can hurt this one
        const free = moves.filter((m) => !(m.pp <= (ctx.spare[m.id] ?? 0) && strength(m.id, [], f.types) <= POWER[m.id][0]));
        for (const m of free.some((m) => strength(m.id, [], f.types) > 0) ? free : moves) {
          const n = strength(m.id, ask.types, f.types);
          if (n > (best?.n ?? 0)) best = { n, slot: m.n, at: f.at };
        }
      }
      const want = best?.slot ?? ATTACKS.map((id) => moves.find((m) => m.id === id)).find(Boolean)?.n ?? moves[0]?.n ?? 0;
      const cur = await e.r8(MOVE_CURSOR + i);
      if ((cur & 1) !== (want & 1)) return want & 1 ? KEY.RIGHT : KEY.LEFT;
      if ((cur & 2) !== (want & 2)) return want & 2 ? KEY.DOWN : KEY.UP;
      memory.press(moves.find((m) => m.n === want)?.id ?? null, text);
      me.healRun = 0;
      [me.aim, me.aims] = [foes.length > 1 ? best?.at ?? null : null, 6];
      note(`> ${e.name} battler ${i} presses ${memory.pressed} at ${me.aim} of ${moves.map((m) => `${m.id}x${m.pp}`).join(' ')}; foes ${JSON.stringify(foes)}`);
      return KEY.A;
    }
    memory.away(BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '');
    // the target's choice: round to the foe wanted before A. A few presses only: outside that choice a direction does nothing
    if (me.aim !== null && me.aim !== undefined && me.aims > 0 && (await e.r8(TARGET)) !== me.aim) { me.aims--; return KEY.RIGHT; }
    me.aim = null;
  }
  return KEY.A;
}
async function signature(e, s) {
  const parts = [s.map, s.x, s.y, s.cb2, await e.r32(SCRIPT_PTR), (await e.rr(STRVAR4, 80)).toString('hex')];
  if (!s.ow) {
    for (let i = 0; i < 4; i++) parts.push((await e.rr(MONS + i * BM.bytes + BM.hp, 2)).toString('hex'), await e.r32(CONTROLLERS + 4 * i));
    if (BATTLE_TEXT !== null) parts.push((await e.rr(BATTLE_TEXT, 60)).toString('hex'));
  }
  return parts.join();
}

class Stop extends Error {}

// "Ask first": what this player's status line shows of the partner's question or of its own wait
const invite = (e) => e.lua(`local i = (coop.client.view or {}).invite
  return i and ((i.out and "out" or "in") .. ":" .. tostring(i.text or i.zone)) or "-"`);
// true while the question is on this player's screen (the walk then stands and reads it)
async function answer(ctx, leg, k, e, s, me, used) {
  const v = await invite(e), asked = /^in:.*Go on\?/.test(v);
  const at = `[${leg.id} ${Math.round(used / 60)} s] ${e.name} at ${posStr(s.p)}`;
  if (v !== me.invite) console.log(`  ${at}: status "${v.replace(/\n/g, ' ')}"`);
  me.invite = v;
  if (!asked) {
    if (me.askedAt !== null) { console.log(`  ${at}: the question LEFT the screen unanswered after ${used - me.askedAt} frames`); ctx.asks.gone++; }
    me.askedAt = null;
    return false;
  }
  if (me.askedAt === null) { me.askedAt = used; me.askFor = ANSWER ?? 120 + Math.floor(random() * 240); ctx.asks.seen++; }
  if (used - me.askedAt >= me.askFor) {
    await e.lua('coop.client:invite_answer(true)');
    console.log(`  ${at}: answered Go after ${used - me.askedAt} frames`);
    ctx.asks.go++;
    me.askedAt = null;
  }
  return true;
}

async function standstill(ctx, leg, k, e, s, want, me) {
  const { facing, live } = await objects(e);
  const gate = await e.lua(GATE_LUA).catch((x) => x.message);
  const m = world.maps.get(s.map), near = (o) => Math.abs(o.x - s.x) <= 4 && Math.abs(o.y - s.y) <= 4;
  console.log(`  STANDSTILL [${leg.id}] ${e.name} ${posStr(s.p)} facing ${facing}: wants ${want?.id ?? (want ? 'grass' : 'nothing')}; next ${JSON.stringify(me.path?.slice(0, 3).map((t) => `${t.dir} ${t.to.map} ${t.to.x},${t.to.y}`) ?? null)}; no path ${me.noPath}; avoided ${JSON.stringify([...me.avoid].filter(([, until]) => until > ctx.tick).map(([t]) => t))}`);
  console.log(`    ${gate}; on screen ${JSON.stringify(live.filter(near))}; warps ${JSON.stringify(m?.warps.filter(near))}; last text "${decode(await e.rr(STRVAR4, 120))}"`);
  const n = `stand-${++ctx.stands}-${leg.id}-${e.name}`;
  await e.shot(join(OUT, `${n}.png`)).catch(() => {});
  await e.save(join(OUT, `${n}.ss0`)).catch(() => {});
}
// At the counter, facing the clerk: what the bag lacks of the list is bought by keys, as far as the money goes
async function shopHere(ctx, e, map, list) {
  const shop = await stock(e, world.maps.get(map));
  for (const [item, count] of list) {
    const row = shop?.items.indexOf(item) ?? -1;
    if (row < 0) throw new Stop(`${map} does not sell item ${item}: ${shop?.items.join(' ') ?? 'no shop list'}`);
    const has = await buyAt(ctx.d, e, { item, count, row, money: Number(await e.lua(MONEY_LUA)) });
    console.log(`  [${ctx.leg}] ${e.name}: the bag holds ${has} of item ${item} (money ${await e.lua(MONEY_LUA)})`);
  }
}

async function playLeg(ctx, leg) {
  const { d } = ctx;
  const ems = [d.A, d.B];
  let used = 0, settled = 0;
  ctx.catch = leg.catch ?? null;
  ctx.flee = !!leg.flee;
  [ctx.healAt, ctx.spare, ctx.revive, ctx.cure] = [leg.healAt ?? 0.35, leg.spare ?? {}, !!leg.revive, !!leg.cure];
  // the room's story mode, which the host picks in the mod's menu: set here without opening it
  if (HELP || leg.individual) await setRule(d, 'free_mode', !!leg.individual); // a write: keys alone leave Together
  if (leg.individual) console.log(`SHORTCUT: [${leg.id}] played with the room's story mode Individual (Together mode cannot pass it: a fault of the mod)`);
  // (the outcome the game still holds from the battle before is no new loss)
  for (const [k, me] of ctx.me.entries()) me.outcome = await ems[k].r8(sym('gBattleOutcome'));
  for (const me of ctx.me) Object.assign(me, { target: 0, shopped: false, counted: false, money: null, lowPP: false, noItem: null, helped: false, waited: 0, following: false, followOff: 0, path: null, still: 0, noPath: 0, visited: null, wait: null, losses: 0, away: false, stay: null, fetching: false, done: false, faced: null, nursed: null, grid: undefined, sw: null, last: null, fought: null, avoid: new Map(), changed: 0, noted: -LOCK_LIMIT * 2, sig: '', wasBattle: false, invite: '-', askedAt: null, menu: null });
  const trail = ctx.trail = [];
  // one of the two stands for half a minute while the other goes ahead alone, as people do
  const lag = leg.ahead ? { k: random() < 0.5 ? 0 : 1, frames: 60 * 30 } : null;
  if (lag) console.log(`  [${leg.id}] ${ems[1 - lag.k].name} goes ahead alone`);
  console.log(`  [${leg.id}] last Center: ${(await Promise.all(ems.map(look))).map((s, k) => `${ems[k].name} ${s.heal}`).join(', ')}`);
  for (; used < leg.frames; used += TICK * 2, ctx.tick++) {
    const seen = [await look(d.A), await look(d.B)];
    for (const [j, o] of seen.entries()) if (o.ow && !o.free) ctx.me[j].heldAt ??= used; else ctx.me[j].heldAt = null;
    for (const k of [0, 1]) { seen[k].partnerMap = seen[1 - k].map; seen[k].partnerY = seen[1 - k].y; }
    // a leg that gives up of its own accord (the walks toward each other of lib/branch-down.mjs)
    if (leg.ends && seen.every((o) => leg.ends(ctx, o))) return used;
    const keys = [0, 0];
    let over = true;
    for (const [k, e] of ems.entries()) {
      const s = seen[k], me = ctx.me[k];
      if (e.crashed) throw new Stop(`${e.name}'s game crashed (jumped to an invalid address)`);
      const bad = e.logs.slice(me.logAt).find((l) => /Lua error|stack traceback|attempt to (index|call|perform|compare)|error in /i.test(l));
      for (const l of e.logs.slice(me.logAt)) {
        if (!/^(trainer battle|pair battle finished|You lost)/.test(l)) continue;
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: ${l} (last Center ${s.heal})`);
      }
      me.logAt = e.logs.length;
      if (bad) throw new Stop(`${e.name}: script error: ${bad}`);
      if (!s.p) throw new Stop(`${e.name} has no game any more`);
      await faint(leg, k, e, s, me);

      me.pos = s;
      const battle = !s.ow;
      // (a branch presses its own keys here: a player who stands, holds the start menu open)
      const own = leg.keys ? await leg.keys(ctx, k, e, s) : null;
      if (own !== null) { keys[k] = own; over &&= (me.done = leg.done(ctx, k, s)) && s.free; me.changed = used; continue; }
      // a lost battle prints nothing when it is one player's own: the game's outcome says it, read while its screen is up. In a
      // shared battle the partner may win it, and the one whose Pokemon all fell blacks out all the same: its money says so
      const lost = (how) => {
        me.counted = true;
        me.away = how.startsWith('blacked out'); // alone: the pair won, the partner is still where the battle was
        ctx.losses.push(`${leg.id} ${e.name}`);
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: ${how} at ${posStr(s.p)}`);
        // a lost leader is met again with more levels and new stock (and, at the League, from its nurse)
        me.shopped = false;
        me.nursed = me.faced = null;
        if ((leg.ground || CANDY) && s.level) {
          leg.frames += 60 * 60 * 90;
          me.target = Math.min(100, Math.max(me.target, s.level + 3));
          console.log(`  [${leg.id}] ${e.name}: trains to level ${me.target} before the next try`);
        }
      };
      if (battle) {
        if (!me.wasBattle) { me.counted = false; me.money = Number(await e.lua(MONEY_LUA)); }
        const outcome = await e.r8(sym('gBattleOutcome'));
        if (outcome === LOST && me.outcome !== LOST) lost('battle lost');
        me.outcome = outcome;
      } else if (s.free && me.money !== null) {
        const money = Number(await e.lua(MONEY_LUA));
        if (money < me.money && !me.counted) lost(`blacked out in a shared battle (money ${me.money} to ${money})`);
        me.money = null;
      }
      if (leg.league && league.HELP && s.free && ctx.tick % 64 === 0 && await league.boost(e, PLAYER_PARTY, s.count) && !me.helped) {
        console.log(`HELP: [${leg.id}] ${e.name}'s party raised in level and stats by memory (again whenever the game recounts them)`);
        me.helped = true;
      }
      if (!battle) me.moves?.reset();
      if (battle && !me.wasBattle) { me.battles++; console.log(`  [${leg.id}] ${e.name} battle/screen at ${s.map} (${s.x},${s.y})`); if (!k) note(`== ${leg.id} at ${posStr(s.p)}`); }
      if (battle && !k) await record(ctx, e);
      me.wasBattle = battle;
      const done = leg.done(ctx, k, s);
      me.done = done;
      if (battle || !me.stay || !about(me.stay, s)) me.stay = { map: s.map, x: s.x, y: s.y, since: used };
      over &&= done && (s.free || !!leg.locked);
      const reading = STORY === 'ask' && await answer(ctx, leg, k, e, s, me, used);

      // the Match Call lesson outside Devon: the game opens the start menu itself and wants POKéNAV, then a call
      const lesson = leg.lesson && !s.free && s.map === '0.3' && s.y < 30 && (me.lesson = (me.lesson ?? 0) + 1) > 90;
      if (lesson) {
        // on the field its texts are read at a person's pace, and the menu's cursor is looked at; the PokéNav's own screen takes one
        // key every 40 ticks from the moment it opens, and one every 10 once the call is on
        if (me.lessonOw !== s.ow) { me.lessonOw = s.ow; me.lessonAt = me.lesson; }
        const t = me.lesson - me.lessonAt, row = s.ow ? await multichoice(e) : null, calls = LESSON.length * 40;
        const step = s.ow ? (row === null ? (t % 8 === 0 ? 'A' : null) : t % 4 ? null : row < POKENAV_ROW ? 'DOWN' : row > POKENAV_ROW ? 'UP' : 'A')
          : t < calls ? (t % 40 ? null : LESSON[t / 40]) : t % 10 ? null : t < calls + 560 ? 'A' : 'B';
        keys[k] = step ? KEY[step] : 0;
        me.path = null;
        me.since = me.changed = used; // a long lesson, not a standstill
      } else if (!s.free) {
        const cb = s.cb2 | 1;
        const at = leg.pick !== undefined && s.ow ? await multichoice(e) : null;
        if (me.faced === s.map) { me.nursed = s.map; me.lowPP = false; }
        if (at !== null && me.menu === null) console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name} menu open, cursor on entry ${at}, wants ${leg.pick}`);
        me.menu = at;
        if (CLOCK.includes(cb)) keys[k] = ctx.tick % 4 === 1 ? KEY.UP : ctx.tick % 4 === 3 ? KEY.A : 0;
        else if (cb === CHOOSER) keys[k] = ctx.tick % 12 === 1 ? (k ? KEY.RIGHT : KEY.LEFT) : ctx.tick % 12 === 4 || ctx.tick % 12 === 7 ? KEY.A : ctx.tick % 12 === 10 ? KEY.B : 0;
        else if (at !== null) keys[k] = ctx.tick % 2 ? (at > leg.pick ? KEY.UP : at < leg.pick ? KEY.DOWN : KEY.A) : 0;
        else if (s.ow && (await yesno(e))) {
          const no = /nickname/i.test(decode(await e.rr(STRVAR4, 160)));
          keys[k] = ctx.tick % 2 ? (no ? KEY.B : KEY.A) : 0;
        } else keys[k] = (battle && leg.battle ? await leg.battle(ctx, k, e) : null) ?? await battleKey(ctx, e, battle, me);
        me.path = null;
      } else {
        // WALK_CANDY=1: standing still on the map, Rare Candies for the lead in place of the training, up to the level it asks for
        const feed = Math.max(me.target ?? 0, leg.candy ?? 0);
        if (CANDY && !done && feed > s.level && (me.badCandy ?? 0) < 3 && ctx.tick % 8 === 0 && (await bagCount(e, 68)) > 0) {
          const up = await candy(d, e, me);
          me.badCandy = up ? 0 : (me.badCandy ?? 0) + 1;
          if (up) me.candies = (me.candies ?? 0) + 1;
          console.log(`  CANDY ${e.name}: L${s.level} ${up ? 'raised' : 'not raised'}, ${me.candies ?? 0} used, asked ${feed}`);
          me.path = null; me.since = me.changed = used;
          continue;
        }
        // the bag between battles: the hurt and the fallen, one item at a time
        if (leg.items && !done && ctx.tick % 16 === 0 && s.count) {
          const { party, have } = await stockOf(e), pick = pickItem(hpOnly(party), have, leg.fieldAt ?? 0.7) ?? (leg.cure ? pickCure(party, have) : null);
          if (pick && me.noItem !== pick.item) {
            console.log(`  [${leg.id}] ${e.name}: item ${pick.item} on slot ${pick.slot} in the field`);
            if (await useItem(d, e, pick, null)) ctx.items[pick.item] = (ctx.items[pick.item] ?? 0) + 1;
            else me.noItem = pick.item;
            me.path = null;
            continue;
          }
        }
        let want = reading || done || (lag?.k === k && used < lag.frames) ? null : leg.want(ctx, k, s);
        const training = !done && me.target > s.level && leg.ground;
        me.training = !!training;
        // (to the grass itself, from any map: a map's edge may lead into a corner of it with no way on, as Verdanturf's upper road
        // into Route 117, and whoever asked for the map alone went in and out of that corner for good)
        if (training) want = { id: `grass:${leg.ground[0]}`, grind: leg.ground[0], box: leg.ground[2] };
        // no detour to a nurse while the partner stands in a scene: it may be waiting for this player (Together)
        // (a door or a warp pad holds the partner for a moment too: that is no scene, and turning round at each one leaves both going
        // back and forth over the pads of a hideout)
        const heldAt = ctx.me[1 - k].heldAt, waited = heldAt !== null && used - heldAt >= 180;
        const nurse = !reading && !done && !waited && (leg.heal !== false || training) ? await healWant(ctx, me, s) : null;
        want = nurse ?? want;
        if (leg.together && ctx.tick >= me.followOff) {
          want = league.together(ctx, k, s, want, !!nurse || (!!training && !ctx.me[1 - k].training));
          if (leg.league) want = league.beside(ctx, k, s, seen[1 - k], want, used, !!nurse || !!training);
          if (want?.near) want = { id: want.id, spots: spotsBy(want.near, s.map) };
        }
        if (!reading && !lag) want = fetch(ctx, k, s, done, used) ?? want;
        if (!want) me.jam = 0; // standing still on purpose is not being held
        if (want) {
          const r = await steer(ctx, k, e, s, want, true);
          if (process.env.WALK_DEBUG && ctx.tick % 450 < 4) console.log(`  steer ${e.name} ${s.x},${s.y}: ${want.id ?? 'grass'} key ${r.key} next ${JSON.stringify(me.path?.slice(0, 4).map((t) => `${t.dir} ${t.to.map} ${t.to.x},${t.to.y}`) ?? null)} noPath ${me.noPath} still ${me.still}`);
          if (r.arrived && want.id?.startsWith('nurse')) me.faced = s.map;
          keys[k] = r.key;
          if (r.arrived && want.buy) {
            await shopHere(ctx, e, s.map, want.buy);
            me.shopped = true;
            keys[k] = 0;
          }
          if (want.id?.startsWith('by:') && me.noPath > 100) { me.followOff = ctx.tick + 300; me.noPath = 0; }
          if (me.noPath > 600) throw new Stop(`${e.name}: no way to ${want.id ?? 'the grass'} from ${posStr(s.p)}`);
          if (random() < 0.03) keys[k] = 0;
        }
      }

      if (!s.free || me.stood !== `${s.map},${s.x},${s.y}`) { me.stood = `${s.map},${s.x},${s.y}`; me.since = used; }
      else if (used - me.since >= STANDSTILL) {
        const want = leg.want(ctx, k, s);
        if (want && !done && ctx.stands < 12) await standstill(ctx, leg, k, e, s, want, me);
        me.since = used;
      }

      // controls locked (or a battle stuck) with nothing on the screen changing
      const sig = s.free ? null : lesson ? used : await signature(e, s);
      if (s.free || sig !== me.sig) {
        if (me.wait) { me.wait.secs = Math.round((used - me.changed) / 60); me.wait = null; }
        me.sig = sig; me.changed = used;
      }
      const locked = used - me.changed;
      // (a long animation, or a slow menu, can hold the partner's screen still for some seconds in the middle of its battle)
      const partnerBusy = used - ctx.me[1 - k].changed < LOCK_LIMIT;
      // a long wait with nothing changing: kept with a picture, to judge whether the screen explains it
      if (locked >= WAIT && !me.wait) {
        const shot = join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-${e.name}.png`);
        await e.shot(shot).catch(() => {});
        const other = seen[1 - k], mod = (x) => x.lua(MOD_LUA).catch((y) => y.message);
        console.log(`  WAIT [${leg.id}] ${e.name} ${s.ow ? 'field' : 'screen'} script ${(await e.r32(SCRIPT_PTR)).toString(16)} ${await mod(e)} | partner ${posStr(other.p)} ${other.free ? 'free' : other.ow ? 'locked' : 'battle'} script ${(await ems[1 - k].r32(SCRIPT_PTR)).toString(16)} ${await mod(ems[1 - k])}`);
        await ems[1 - k].shot(join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-partner.png`)).catch(() => {});
        for (const g of ems) await g.save(join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-${g.name}.ss0`)).catch(() => {});
        ctx.waits.push(me.wait = { secs: WAIT / 60, who: e.name, leg: leg.id, at: posStr(s.p), battle: !s.ow, shot, text: decode(await e.rr(STRVAR4, 120)) });
      }
      if (me.wait) me.wait.secs = Math.round(locked / 60);
      if (locked > LOCK_LIMIT && (used - me.noted > LOCK_LIMIT || used < me.noted)) {
        me.noted = used;
        console.log(`  NOTE: ${e.name} locked over ${LOCK_LIMIT / 60} s at ${posStr(s.p)} while the partner goes on; last text: "${decode(await e.rr(STRVAR4, 200))}"`);
      }
      // a shared choice (a fossil, a starter) holds one player until the other, who may be a whole cave away, makes theirs
      if (locked > (partnerBusy ? LOCK_LIMIT * 30 : leg.lock ?? LOCK_LIMIT)) {
        const text = decode(await e.rr(STRVAR4, 200));
        throw new Stop(`${e.name} locked for ${Math.round(locked / 60)} s at ${posStr(s.p)}${s.ow ? '' : ' (not in the field)'}; last text: "${text}"`);
      }
    }
    if (ctx.tick % 30 === 0) {
      trail.push(seen.map((s, k) => `${ems[k].name} ${posStr(s.p)} ${s.free ? 'free' : s.ow ? 'locked' : 'battle'} L${s.lead?.level ?? '-'} hp ${s.lead?.hp ?? '-'}/${s.lead?.maxHp ?? '-'} town ${s.v('TOWN')} r101 ${s.v('R101')} lab ${s.v('LAB')}`).join(' | '));
      if (ctx.tick % 450 === 0) {
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${trail.at(-1)}`);
        for (const e of ems) await e.shot(join(OUT, `now-${e.name}.png`)).catch(() => {});
        // the latest states, to study a walk that was stopped by hand
        for (const e of ems) await e.save(join(OUT, `now-${e.name}.ss0`)).catch(() => {});
        ctx.shots = (ctx.shots ?? 0) + 1;
        for (const [k, e] of ems.entries()) if (!seen[k].ow && ctx.shots <= 60) await e.shot(join(OUT, `battle-${ctx.shots}-${leg.id}-${e.name}.png`)).catch(() => {});
      }
    }
    settled = over ? settled + 1 : 0;
    if (settled >= 8) return used;
    // a walker taps B now and then, as people do to run or to skip text; never the one who is reading the question
    if (STORY === 'ask') for (const k of [0, 1]) if (seen[k].free && ctx.me[k].askedAt === null && random() < 0.2) keys[k] |= KEY.B;
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(TICK);
    await d.A.keys(0); await d.B.keys(0); await d.step(TICK);
    badLine(d, TICK * 2, (x) => console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${x}`));
  }
  throw new Stop(`not over after ${Math.round(leg.frames / 3600)} minutes of game time`);
}
const intro = (e) => e.lua(INTRO_LUA);

async function newGame(ctx) {
  const { d } = ctx;
  const trail = ctx.trail = [];
  let last = '';
  for (let used = 0, n = 0; used < 60 * 60 * 10; used += 30, n++) {
    if (n % 20 === 0) {
      const now = `A ${await intro(d.A).catch((x) => x.message)} | B ${await intro(d.B).catch((x) => x.message)}`;
      if (now !== last) trail.push(`${used}: ${now}`);
      last = now;
      if (n % 100 === 0) for (const e of [d.A, d.B]) await e.shot(join(OUT, `now-${e.name}.png`)).catch(() => {});
    }
    // a game already free in the truck is left alone: another A reads a box there, and the two are then never free at once
    const there = [];
    for (const e of [d.A, d.B]) { const s = await look(e); there.push(s.free && s.map === '25.40'); }
    if (there[0] && there[1]) return used;
    const late = random() < 0.2;
    const [ka, kb] = [there[0] ? 0 : await introKey(d.A, KEY.A), there[1] ? 0 : await introKey(d.B, KEY.A)];
    await d.A.keys(ka); if (!late) await d.B.keys(kb);
    await d.step(4);
    await d.A.keys(0); await d.B.keys(late ? kb : 0);
    await d.step(4);
    await d.B.keys(0);
    await d.step(22);
  }
  throw new Stop(`the two new games do not both reach the truck: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
}
async function check(ctx) {
  const { d } = ctx;
  let a, b, ja, jb;
  const same = await d.until(async () => {
    [a, b, ja, jb] = [await sharedStory(d.A), await sharedStory(d.B), await joint(d.A), await joint(d.B)];
    return a === b && ja === jb;
  }, { max: 900 });
  if (same < 0) throw new Stop(`the two games are not at the same point of the story: A against B ${diffList(a, b)}; joint save A ${ja}, B ${jb}`);
  const out = [];
  if (STORY) {
    const got = [await d.A.lua('return coop.client:_rules().story_follow'), await d.B.lua('return coop.client:_rules().story_follow')];
    if (got.some((g) => g !== STORY)) throw new Stop(`story_follow is not "${STORY}" in both games: ${got}`);
    out.push(`story_follow ${got.join('/')}`);
  }
  for (const e of [d.A, d.B]) {
    const s = await look(e);
    const money = Number(await e.lua(MONEY_LUA));
    if (!(money >= 0 && money <= 999999)) throw new Stop(`${e.name}: money ${money}`);
    const l = s.lead;
    if (s.count && !(l && l.species > 0 && l.species < 412 && l.level >= 1 && l.level <= 100 && l.hp <= l.maxHp && l.maxHp > 0)) throw new Stop(`${e.name}: lead ${JSON.stringify(l)}`);
    out.push(`${e.name} ${posStr(s.p)} party ${s.count}${l ? ` species ${l.species} L${l.level} ${l.hp}/${l.maxHp}` : ''} money ${money}`);
    await e.shot(join(OUT, `leg-${ctx.leg}-${e.name}.png`)).catch(() => {});
  }
  return out.join('; ');
}
async function evidence(ctx, name, why) {
  const dir = join(OUT, `fail-${name}`);
  mkdirSync(dir, { recursive: true });
  for (const e of [ctx.d.A, ctx.d.B]) {
    await e.shot(join(dir, `${e.name}.png`)).catch(() => {});
    await e.save(join(dir, `${e.name}.ss0`)).catch(() => {});
    for (const x of ['.crash', '.crash.mem']) if (existsSync(e.sav + x)) copyFileSync(e.sav + x, join(dir, `${e.name}${x}`)); // the host's record of a crash
    writeFileSync(join(dir, `${e.name}.log`), e.logs.join('\n'));
  }
  writeFileSync(join(dir, 'why.txt'), `${why}\n${await ctx.d.diag().catch((x) => x.message)}\n${(ctx.trail ?? []).join('\n')}\n`);
  writeFileSync(join(dir, 'server.log'), ctx.d.serverLog.join('\n'));
  return dir;
}
const state = (leg, n) => join(OUT, `after-${leg}-${n}.ss0`);
const from = (leg, n) => join(START, `after-${leg}-${n}.ss0`);
if (process.env.FAINT) LEGS.push(meet);
// the legs after Wattson, walked after the reunion (their names are new, so --from takes the older ones as before)
const around = (map, x, y) => talkSpots(world, world.maps.get(map), x, y).map((t) => ({ ...t, map }));
const LEAGUE = league.leagueLegs({ talk, onMap, tile, spot, center, around, world, look, synced });
const order = ['new-game', ...LEGS.map((l) => l.id), 'save', 'reunion', ...LEAGUE.map((l) => l.id)];
oneNameEach(order);
if (!order.includes(UNTIL) || (FROM && !order.includes(FROM))) throw new Error(`the legs are ${order.join(', ')}`);

const ctx = { world, items: {}, losses: [], tick: 0, waits: [], stands: 0, asks: { seen: 0, go: 0, gone: 0 }, me: [{ logAt: 0, battles: 0, healWanted: false }, { logAt: 0, battles: 0, healWanted: false }] };
const before = FROM ? order[order.indexOf(FROM) - 1] : null;
if (!HELP && (faintTag || STORY || process.env.COOP_BENCH_UNLOCK)) throw new Error('KEYS ONLY: a forced loss, a story mode or a bench unlock writes into the game: not without WALK_HELP=1');
if (before && !(existsSync(from(before, 'A')) && existsSync(from(before, 'B')))) throw new Error(`no states after ${before} in ${OUT}`);
const chain = !HELP && before ? chainOf(START, before) : [];
const commit = execSync('git log -1 --format=%h', { encoding: 'utf8' }).trim();
// its own emulator folder: walks run side by side would otherwise share game.sav and eval-N.lua ("Lua returned no result")
const dropJob = ownJob('walk');
ctx.d = await Duo.start({ apart: true, ...(before ? { stateA: from(before, 'A'), stateB: from(before, 'B') } : {}) });
let name = 'connect', failed = false;
console.log(`battle moves ${CHOOSE_MOVE !== null && MOVE_CURSOR !== null ? 'chosen by the walk' : 'the first one only (no move menu symbols)'}`);
console.log(`walk: seed ${SEED}, story ${STORY ?? 'auto'}${process.env.COOP_NET ? ` network ${process.env.COOP_NET}` : ' 0 ms'}${before ? ` resumed after ${before} (not a continuous run)` : ''}, evidence in ${OUT}`);
try {
  await ctx.d.connect();
  console.log(HELP ? 'WALK_HELP=1: the team is made strong by memory' : `KEYS ONLY: every write into the games is refused${chain.length ? `; resumed on ${chain.length} legs walked by keys from the new game` : ''}`);
  // as the app sends a player's settings before a game: cheat mode confirmed and Unlimited Rare Candies on; nothing else, and before the seal
  if (CANDY) {
    for (const e of [ctx.d.A, ctx.d.B]) await e.lua('coop.client.options = { convenience = {}, cheats = { rare_candies = true, money = false, flee = false }, free_mode = false }');
    console.log('WALK_CANDY=1: the app\'s cheat "Unlimited Rare Candies" is on in both games; levels come from candies used by keys, not from training');
  }
  if (!HELP) sealGames([ctx.d.A, ctx.d.B], [GATE_LUA, MOD_LUA, INTRO_LUA, GIRL_LUA, MONEY_LUA, sharedLua]);
  // set on both: before a game exists the guest may not have the host's rules yet
  if (STORY) for (const e of [ctx.d.A, ctx.d.B]) await e.lua(`coop.client:set_rule("story_follow", "${STORY}")`);
  const all = [{ id: 'new-game', run: () => newGame(ctx) }, ...LEGS.map((l) => ({ id: l.id, run: () => playLeg(ctx, l) })),
    { id: 'save', run: async () => {
      const was = await joint(ctx.d.A);
      const r = await saveFromMenu(ctx.d, ctx.d.A);
      if (!(r.asked && r.frames >= 0 && (await joint(ctx.d.A)) === was + 1 && (await joint(ctx.d.B)) === was + 1)) {
        throw new Stop(`the joint save from A's start menu does not end: asked ${r.asked}, ${r.frames} frames, joint save A ${await joint(ctx.d.A)}, B ${await joint(ctx.d.B)}`);
      }
      return r.frames;
    } },
    { id: 'reunion', run: async () => {
      const { d } = ctx;
      await d.A.reset(); await d.B.reset();
      let frames = 0;
      for (const e of [d.A, d.B]) {
        // the second game follows the first one's CONTINUE by itself: press keys only if it did not
        if (e === d.B && (await d.until(() => inOverworld(e), { max: 900 })) >= 0) continue;
        const f = await continueGame(d, e);
        if (f < 0) throw new Stop(`${e.name}: CONTINUE does not reach the field after the restart`);
        frames += f;
      }
      if ((await d.until(() => synced(d), { max: 1800 })) < 0) throw new Stop('the two restarted games do not find each other again');
      return frames;
    } }, ...LEAGUE.map((l) => ({ id: l.id, run: l.run ? () => l.run(ctx, ctx.d) : () => playLeg(ctx, l) }))];
  const list = BRANCH ? BRANCH.legs(all, [...LEGS, ...LEAGUE], ctx, playLeg, synced) : all.slice(order.indexOf(FROM ?? 'new-game'), order.indexOf(UNTIL) + 1);
  for (const leg of list) {
    name = ctx.leg = leg.id;
    const t0 = Date.now();
    const frames = await leg.run();
    const sum = await check(ctx);
    console.log(`LEG ${leg.id}: ok, ${Math.round(frames / 60)} s of game time, ${Math.round((Date.now() - t0) / 1000)} s real; ${sum}`);
    console.log(`  so far: ${ctx.losses.length} battles lost (${ctx.losses.join(', ') || 'none'}); items used ${JSON.stringify(ctx.items)}`);
    ctx.items = {}; ctx.losses = [];
    await ctx.d.A.save(state(leg.id, 'A')); await ctx.d.B.save(state(leg.id, 'B'));
    // the flash too, so a --from run continues with the same saved game
    for (const e of [ctx.d.A, ctx.d.B]) if (existsSync(e.sav)) copyFileSync(e.sav, join(OUT, `after-${leg.id}-${e.name}.sav`));
    if (!HELP) markLeg(OUT, leg.id, order[order.indexOf(leg.id) - 1] ?? 'new-game-start', commit);
  }
  console.log(`walk: reached ${UNTIL}`);
  await BRANCH?.record(ctx, OUT, MONEY_LUA, true);
} catch (x) {
  failed = true;
  const why = x instanceof Stop ? x.message : x.stack ?? x.message;
  console.log(`LEG ${name}: STOPPED: ${why}`);
  console.log(`evidence: ${await evidence(ctx, name, why).catch((e) => `not written: ${e.message}`)}`);
} finally {
  const worst = [...ctx.waits].sort((a, b) => b.secs - a.secs).slice(0, 3);
  if (STORY === 'ask') console.log(`questions seen ${ctx.asks.seen}, answered Go ${ctx.asks.go}, left the screen unanswered ${ctx.asks.gone}`);
  console.log(`waits of ${WAIT / 60} s or more with nothing changing: ${ctx.waits.length}`);
  for (const w of worst) console.log(`  ${w.secs} s ${w.who} in ${w.leg} at ${w.at}${w.battle ? ' (battle)' : ''}: "${w.text}" ${w.shot}`);
  await ctx.d.close();
  dropJob();
}
process.exit(failed ? 1 : 0);
