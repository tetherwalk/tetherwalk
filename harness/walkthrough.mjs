#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// A continuous co-op playthrough of FireRed up to the Cascade Badge, played by walking: a new game paired from power-on, then the
// legs of harness/lib/walk-route.mjs one after the other with key presses only (no warp, no progress written into memory), the
// joint save, and both games restarted and reunited at the end. After every leg both games must be at the same point of the story; a game that stays locked, frozen or
// crashed stops the walk, which leaves screenshots, logs and states of both games behind.
//
//   node harness/walkthrough.mjs [--seed N] [--until LEG] [--from LEG]
//
// --seed varies the timing of the players (and of the simulated network, with COOP_NET=80/30). --from resumes from the states
// an earlier run of the same seed saved after the leg before LEG (a development aid: such a run is not a continuous one).
import { mkdirSync, writeFileSync, existsSync, copyFileSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { execSync } from 'node:child_process';
import { lineCuts } from './lib/walk-cuts.mjs';
import { GIRL_LUA, introKey } from './lib/walk-girl.mjs';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const SEED = Number(arg('seed', 1)), UNTIL = arg('until', 'reunion'), FROM = arg('from', null);
if (process.env.COOP_NET) process.env.COOP_NET_SEED = String(SEED);
// the game as players get it: a shared text box waits for both
process.env.COOP_BENCH_DIALOGUE = 'default';

const { Duo } = await import('./lib/duo.mjs');
const { KEY, LOCAL, ownJob } = await import('./lib/emu.mjs');
const { A, bagCount, pos, posStr, flag, varGet, partyMon, inOverworld, setFlag, clearFlag, setVar, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM, BATTLERS_COUNT, cb2, bagAll } = await import('./lib/game.mjs');
const { PLACE, K, sym, REC, FAMILY, dataFile, titleCb2 } = await import('./lib/addr.mjs');
const { readWorld, findPath, occupied } = await import('./lib/nav.mjs');
const { legs, places, isGrass, BADGE_FLAG, nurseSpots, MUSEUM_GUIDE, concede, aside } = await import('./lib/walk-route.mjs');
const { askSeam, atSeam } = await import('./lib/walk-seam.mjs');
const { leagueLegs, homeLeg, called } = await import('./lib/walk-league.mjs');
const rr41 = await import('./lib/walk-rr41.mjs');
const { rr41Side } = await import('./lib/walk-rr41-side.mjs');
const { MoveMemory, REQUEST, aim, bestAttack, damage, newerSteel, offered, soften, strength } = await import('./lib/walk-moves.mjs');
const { Bot } = await import('./lib/bot.mjs'); // only its keys for the screen that picks who enters a battle
const { HELP, MOVE, strengthen, partyMoves, teach, toHead, buy, makeWay, liveMap, menuKey, talking, CUT_TREE, CANDY } = await import('./lib/walk-field.mjs');
const { learnKey, menuAsk, moveTable, romMoves, planMoves, romWeights } = await import('./lib/walk-team.mjs');
const { plan, next: nextOut, options, hit, choose, alone, relief, together, IMPOSTER, hiddenType } = await import('./lib/walk-plan.mjs');
const { ITEM, pickItem, useInField, useInBattle, useCandy, switchInBattle } = await import('./lib/walk-items.mjs');
const { faint, faintTag, meet } = await import('./lib/faint.mjs');
const { catchKey, partyShown } = await import('./lib/walk-catch.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { sealGames, markLeg, chainOf, oneNameEach } = await import('./lib/keys-only.mjs');
const { sharedStory, sharedLua, diffList, recapOn, replaying, passRecap } = await import('./lib/continue-bench.mjs');
const { rrFlag } = await import('./lib/boot.mjs');
const { yesno, confirming } = await import('./scenarios/frlg-starters-pick.mjs');
const { joint, saveFromMenu, synced, tap } = await import('./scenarios/joint-save.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');

if (FAMILY !== 'frlg') throw new Error(`the walk is FireRed's and LeafGreen's, not ${REC.id}'s`);

const TICK = 8; // frames a key is held, then released: a tile is two of them
const DPAD = KEY.UP | KEY.DOWN | KEY.LEFT | KEY.RIGHT;
const LOCK_LIMIT = Number(process.env.WALK_LOCK_S ?? 30) * 60; // frames a game may stay locked with nothing changing
const WAIT = 20 * 60; // frames with nothing changing that count as a wait
const STANDSTILL = 30 * 60; // frames a free game may stand on one tile before the walk says why
const PEN = 3, PEN_TIME = 40 * 60 * 60; // tiles and frames: both going round in a place this small, with no battle, for this long
const STALL = 120 * 60; // frames of the field with neither player changing tile that end the leg: a walk going round in place
// ticks behind a tree with nobody coming to cut it before another short way is looked for, or the cutter is called back (well
// under STALL, which would end the leg first); much sooner when the cutter waits at a tree of its own, as then neither moves
const TREE_WAIT = 300, BOTH_WAIT = 90;
const LIVED = 8; // so many lost battles of a leg start its time again
const SEEN = 600; // ticks a map just left is taken to be as it was seen
const REGROWN = 120; // ticks the partner is held by a tree the cutter does not see before the cutter leaves the map for it
const PAST_MATE = 40; // steps a way round the partner may cost before the way past them is kept
const JOIN_MAX = 80; // steps: a partner waiting at a tree further off than this is not walked to, both go on by their goals
// each hack keeps its states in a folder of its own; --dir keeps a run's states apart from another of the same seed
const BASE = join(LOCAL, 'walk', arg('dir', `${REC.id === 'rr41' ? 'rr41-' : ''}seed${SEED}${process.env.COOP_NET ? '-net' : ''}`));
const OUT = BASE + faintTag;
mkdirSync(OUT, { recursive: true });

const game = loadGame(REC.id), world = readWorld(game, 'frlg');
const at = places(world);
const BADGE = BADGE_FLAG();
const RR = REC.id === 'rr41';
// the hack's own move table: which attack is which, and whether it hits with attack or special attack
const MOVES_OF = RR ? romMoves(game.rom) : null;
if (RR) newerSteel();
const PLAN_OF = RR ? planMoves(game.rom) : null, weightOf = RR ? romWeights(game.rom) : null;
const GYM_OPEN = RR ? at.museum.objects.find((o) => o.lid === MUSEUM_GUIDE).flag : null;
// the mod's drawn partner
const PARTNER = 0xf1;
const ITEM_BALL = 92; // the graphics of an item lying on the ground
const ROCK = 96; // the graphics of a rock that is smashed
// the mod's drawn followers: they stop nobody, so no way is planned round them
const FOLLOWERS = [0xf0, 0xf3];
// the difficulty flags Radical Red leaves set, in both games
const modeOf = async (e) => (await Promise.all(rr41.MODE.flags.map((n) => rrFlag(e, K[n])))).join('');

const badLine = lineCuts(SEED); // WALK_CUTS
let rnd = SEED * 2654435761 >>> 0;
const random = () => { rnd = (rnd + 0x6D2B79F5) >>> 0; let t = Math.imul(rnd ^ (rnd >>> 15), 1 | rnd); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

const sharedOrNull = (name) => { try { return sym(name); } catch { return null; } };
const CHOOSE_MOVE = sharedOrNull('HandleInputChooseMove'), MOVE_CURSOR = sharedOrNull('gMoveSelectionCursor');
const BUFFER_A = sym('gBattleBufferA');
const CONTROLLERS = sym('gBattlerControllerFuncs'), MONS = sym('gBattleMons'), STRVAR4 = sym('gStringVar4'), BATTLE_TEXT = sharedOrNull('gDisplayedStringBattle');
const CHOOSE_ACTION = sharedOrNull('HandleInputChooseAction#1'), ACTION_CURSOR = sharedOrNull('gActionSelectionCursor');
const OPPONENT = sharedOrNull('gTrainerBattleOpponent_A');
const PARTY_OUT = sharedOrNull('gBattlerPartyIndexes'); // the party place of each battler, kept in both games
const BATTLE_TYPE = sharedOrNull('gBattleTypeFlags'), BATTLE_TRAINER = 1 << 3, BATTLE_SAFARI = 1 << 7;
const BATTLE_LINK = 1 << 1, BATTLE_MASTER = 1 << 2; // linked and not the master: the game that joined
const BATTLE_MULTI = 1 << 6; // two against the trainer, three places each
// attacks the walk knows to deal damage: Razor Leaf, Tackle, Scratch, Vine Whip, Water Gun, Bubble, Bite
const ATTACKS = [75, 33, 10, 22, 55, 145, 44, 345, 34, 202, 352, MOVE.surf, MOVE.strength, MOVE.cut]; // 202 Giga Drain and 352 Water Pulse, taught by their TMs
const SCRIPT_PTR = A.sGlobalScriptContext + 8;

// the only Lua of the walk's own, all reads (a run by keys refuses any other: lib/keys-only.mjs)
const GATE_LUA = 'local c = coop.client return ("real_gate %s free %s in_room %s remote %s"):format(tostring(c.real_gate), tostring(c.free), tostring(c.in_room), c.remote and (c.remote.group .. "." .. c.remote.map .. " " .. c.remote.x .. "," .. c.remote.y) or "nil")';
const CPU_LUA = 'return string.format("%x %x", emu:readRegister("pc"), emu:readRegister("cpsr"))';
const FELLED_LUA = 'local n = coop.client.npcs local g = {} for l in pairs(n.gone) do g[#g + 1] = l end return ("out %d in %d run %d gone %s"):format(n.stats.fo_out, n.stats.fo_in, n.stats.fo_run, table.concat(g, ","))';
const INTRO_LUA = `local s = coop.client.screen; local l = s.last
  local pp = {}; for k, v in pairs(s.pp) do pp[#pp + 1] = k .. "=" .. (v[0] and "r0" or "-") end
  return ("mine %s sent %s waiting %s theirs [%s] adv %s mode %s stage %s step %x page %s ready %s partner %s hold %s named %s together %s shared %s passedkeys %d"):format(tostring(s.mine and s.mine.key), tostring(s.mine and s.mine.sent), tostring(s.waiting), table.concat(pp, ","), tostring(next(s.adv)), tostring(s.mode), tostring(s.stage), s:speech_step() or 0, tostring(l and l.key), tostring(l and l.ready), tostring(s.peer), tostring(s.hold ~= nil), tostring(s.named), tostring(s.together), tostring(s.shared), (function() local n = 0; for _ in pairs(s.passed) do n = n + 1 end; return n end)())`;
const MONEY_LUA = 'return tostring(coop.client.save:money())';

// The weather a battle's screen shows, as the plan takes it
const WEATHER = sharedOrNull('gBattleWeather');
async function sky(e, me) {
  const w = WEATHER === null ? 0 : await e.r16(WEATHER);
  Object.assign(me.field ??= {}, { rain: !!(w & 0x7), sun: !!(w & 0x60), hail: !!(w & 0x180) });
  if (w & 0x180) me.hail = true;
  if (w !== (me.weather ?? 0)) console.log(`  ${e.name} weather 0x${(me.weather = w).toString(16)}`);
}

const decode = (b) => {
  let s = '';
  for (const c of b) {
    if (c === 0xff) break;
    s += c >= 0xbb && c <= 0xd4 ? String.fromCharCode(65 + c - 0xbb) : c >= 0xd5 && c <= 0xee ? String.fromCharCode(97 + c - 0xd5)
      : c >= 0xa1 && c <= 0xaa ? String(c - 0xa1) : c === 0 || c === 0xfe || c === 0xfa || c === 0xfb ? ' ' : c === 0xad ? '.' : c === 0xb8 ? ',' : '';
  }
  return s;
};

// What a game shows now
async function look(e) {
  const p = await pos(e);
  const ow = await inOverworld(e);
  const s = { ow, p, map: p ? `${p.group}.${p.map}` : null, x: p?.x, y: p?.y, cb2: await e.r32(A.gMain + 4) };
  s.free = ow && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
  if (!p) return s;
  s.count = await e.r8(PLAYER_PARTY_COUNT);
  if (s.count >= 1 && s.count <= 6) {
    const m = await partyMon(e, 0);
    const b = await e.rr(PLAYER_PARTY + 86, 4);
    s.lead = { species: m.species, level: m.level, exp: m.exp, hp: b.readUInt16LE(0), maxHp: b.readUInt16LE(2) };
  }
  if (RR) s.party = await partyShown(e, s.count);
  s.vars = { lab: await varGet(e, PLACE.lab.scene), mart: await varGet(e, PLACE.parcel.var) };
  s.dex = (await flag(e, PLACE.lab.dexFlag)) === 1;
  s.badge = (await flag(e, BADGE)) === 1;
  s.has = await flagBits(e);
  s.live = (await objects(e)).live;
  if (RR) s.gymShut = !(await rrFlag(e, GYM_OPEN));
  return s;
}

// The player's own object and the others on screen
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
  const b = await e.rr(p + K.SB1_FLAGS, 0x120);
  const ext = RR ? await e.rr(PLACE.extFlags, 0x100) : null; // Radical Red's own flags, past the game's
  const bit = (at, n) => ((at[n >> 3] >> (n & 7)) & 1) === 1;
  return (id) => (RR && id >= 0x900 ? bit(ext, id - 0x900) : bit(b, id));
}

// The next key on the way to what `want` asks for; `arrived` when there
// with nothing of its own left to do, a player still comes to the partner at a tree: the one who cannot cut up to where the
// cutter waits, the cutter back to a partner that calls it (steer picks the goal in both)
const within = (at, s, x, y) => at.map === s.map && Math.abs(at.x - s.x) <= x && Math.abs(at.y - s.y) <= y;
// the tree a partner calls about is still on this player's screen: being beside the partner is not enough, it is to be cut
// (the partner's drawing is an object of the map too: standing where the tree was, it is no tree)
const standing = (call, s) => !!call?.tree && call.tree.map === s.map && s.live.some((o) => o.lid !== PARTNER && o.map === s.map && o.x === call.tree.x && o.y === call.tree.y);
function toTree(ctx, k, s) {
  const cuts = !!ctx.me[k].known?.has(MOVE.cut), held = cuts ? ctx.me[1 - k].calls : ctx.me[1 - k].treeWait;
  if (!held || ctx.tick - held.tick >= 10 || (within(held, s, cuts ? 1 : 3, cuts ? 1 : 3) && !(cuts && standing(held, s)))) return null;
  return { walk: () => false, id: 'join' };
}

// A tree that grew again in the partner's game alone (their game loaded its map anew after the cut, the cutter's did not):
// the cutter sees nothing to cut. It leaves the map, so that its own tree grows again, and comes back to cut it with the
// partner by. Null when there is no such tree.
function regrown(ctx, k, s) {
  const me = ctx.me[k], them = ctx.me[1 - k], t = them.behindTree, held = !!t && ctx.tick - them.behindLast < 10;
  if (!me.known?.has(MOVE.cut) || !s.p) return null;
  if (!me.reload) {
    const unseen = held && within(t, s, 6, 4) && !s.live.some((o) => o.map === t.map && o.x === t.x && o.y === t.y);
    if (!unseen) { me.unseen = null; return null; }
    if (ctx.tick - (me.unseen ??= ctx.tick) <= REGROWN) return null; // the mod takes a moment to fell it over there too
    me.reload = { map: t.map, away: false }; me.unseen = null;
    console.log(`  ${k ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}): the tree at ${t.map} ${t.x},${t.y} still holds the partner, leaves the map and cuts it again`);
  }
  if (s.map !== me.reload.map) me.reload.away = true;
  const { map, away } = me.reload;
  if (!away) return { walk: (q) => q.map !== map, id: 'off the map', reload: true };
  const mate = them.pos;
  if (!held || !mate || (s.map === map && within(mate, s, 1, 1))) { me.reload = null; return null; }
  return { walk: (q) => q.map === mate.map && q.x === mate.x && q.y === mate.y, id: 'back to cut it again', reload: true };
}

async function steer(ctx, k, e, s, want, fight) {
  const me = ctx.me[k];
  if (want.key) return { key: KEY[want.key] }; // a key held as it is (an arrow mat whose warp is not in the map data)
  const world = me.world ?? ctx.world; // the player's own view: its current map's collision as it is now
  const can = (move) => !!me.team && !!me.known?.has(move), mateCuts = !!ctx.me[1 - ctx.me.indexOf(me)].known?.has(MOVE.cut);
  // the partner who cuts stands at a tree and this player is not there yet: up to them, by a way that needs no tree (the
  // shortest ways of two players part, and each would stand at its own tree for good)
  const held = ctx.me[1 - k].treeWait, join = !!me.team && !can(MOVE.cut) && !!held && ctx.tick - held.tick < 10 &&
    !(me.ownWay > ctx.tick) && !(held.map === s.map && Math.abs(held.x - s.x) <= 3 && Math.abs(held.y - s.y) <= 3);
  const by = ctx.me[1 - k].pos, shunned = (mapKey, o) => me.shun?.has(`${mapKey} ${o.x},${o.y}`) && !(by?.map === mapKey && Math.abs(by.x - o.x) <= 6 && Math.abs(by.y - o.y) <= 6);
  const trees = me.team && !join && (can(MOVE.cut) || mateCuts) ? (mapKey) => world.maps.get(mapKey).objects.filter((o) => o.gfx === CUT_TREE && !shunned(mapKey, o)) : () => [];
  // an item ball may close the only way (B2F's maze): a player picks it up and goes on. A rock is broken the same way, by A
  // alone: Radical Red asks no move for it, only the sixth badge and HM06 (both had by then, from May in Fuchsia)
  const smash = RR && !!s.has?.(0x825);
  const ball = (mapKey, x, y) => !!me.team && world.maps.get(mapKey).objects.some((o) => (o.gfx === ITEM_BALL || (smash && o.gfx === ROCK)) && o.x === x && o.y === y);
  const spot = want.spots?.find((t) => t.map === s.map && t.x === s.x && t.y === s.y);
  const { facing, live: all } = await objects(e);
  // Both on one real tile: the mod draws the partner beside, and whoever holds towards that drawing walks through it
  // (lua/lib/coop/ghost.lua _ghost_pass), so it is nothing to plan round or to step aside from
  const mate = ctx.me[1 - k].pos, stacked = !!mate && mate.map === s.map && mate.x === s.x && mate.y === s.y;
  // one through with its leg goes nowhere: the way leads through its drawing too (held, not tapped), or it would block a passage
  const passable = stacked || !!ctx.me[1 - k].over;
  const live = passable ? all.filter((o) => o.lid !== PARTNER) : all;
  // called back by a partner held behind a tree: to its very tile, which takes the way through that tree and cuts it
  const call = ctx.me[1 - k].calls, felling = standing(call, s), answer = !want.reload && can(MOVE.cut) && !!call && ctx.tick - call.tick < 10 &&
    (felling || !within(call, s, 1, 1));
  // (also from a thing it asks for again and again: the mod may hold that thing until the partner is by, as Vermilion's bins)
  if (spot && !answer) {
    me.atSpot = ctx.tick;
    if (facing !== spot.dir) return { key: KEY[spot.dir] };
    return { key: ctx.tick % 2 ? KEY.A : 0, arrived: true };
  }
  let goal = want.walk;
  if (want.spots) goal = (t) => want.spots.some((w) => w.map === t.map && w.x === t.x && w.y === t.y);
  // to and fro: any tile of the grass, or of the box a cave's training names, but the one stood on
  const box = want.grind?.r ? want.grind : null;
  if (want.grind) goal = (t) => (want.on && t.map !== want.on ? false
    : box ? t.map === (want.on ?? s.map) && Math.abs(t.x - box.x) <= box.r && Math.abs(t.y - box.y) <= box.r && !world.maps.get(t.map).warps.some((w) => w.x === t.x && w.y === t.y)
    : isGrass(world, world.maps.get(t.map), t.x, t.y) && (!want.grind.inside || t.map === want.grind.inside)) && !(t.map === s.map && t.x === s.x && t.y === s.y);
  const seam = atSeam(ctx, k, s);
  if (seam?.wait) { me.still = 0; me.path = null; return { key: 0, waits: true }; }
  if (!seam && !join && !answer && goal(s)) return { key: 0, arrived: true };

  if (join) goal = (t) => t.map === held.map && Math.abs(t.x - held.x) <= 3 && Math.abs(t.y - held.y) <= 3;
  // onto the tree itself, so that the way there cuts it; then to the partner's tile
  // (a tile beside the partner once theirs has proved shut: just over a map's edge the tree is not known to stand yet, and
  // the partner waits on the very tile the way leads by)
  const reach = answer && !felling && (me.avoid.get(`${call.map},${call.x},${call.y}`) ?? 0) > ctx.tick ? 1 : 0;
  if (answer) goal = felling ? (t) => t.map === call.tree.map && t.x === call.tree.x && t.y === call.tree.y
    : (t) => t.map === call.map && Math.abs(t.x - call.x) + Math.abs(t.y - call.y) <= reach && !(reach && t.x === call.x && t.y === call.y);
  if (seam) goal = seam.goal;
  const here = `${s.map},${s.x},${s.y}`, id = seam ? 'make room at the edge of the map' : answer ? 'back to the partner behind a tree' : join ? 'join the partner at a tree' : want.grind ? 'grind' : want.id;
  me.still = here === me.here ? me.still + 1 : 0;
  me.here = here;
  // the partner really standing on the next tile (two meeting head on in a narrow place): B alone gives way, two tiles
  // off and back; A keeps to its way and goes on once it is open
  const ahead = me.path?.find((st) => st.from.map === s.map && st.from.x === s.x && st.from.y === s.y);
  // (a step into a warp ends on another map: what may be taken is the warp's own tile, by who has just come out of it)
  const nextTile = ahead && ahead.to.map !== s.map ? { map: s.map, x: s.x + (ahead.dir === 'RIGHT') - (ahead.dir === 'LEFT'), y: s.y + (ahead.dir === 'DOWN') - (ahead.dir === 'UP') } : ahead?.to;
  if (k === 1 && !passable && me.still >= 5 && !(me.detour > ctx.tick) && nextTile && live.some((o) => o.lid === PARTNER && o.x === nextTile.x && o.y === nextTile.y)) {
    me.detour = ctx.tick + 30; me.from = { map: s.map, x: s.x, y: s.y }; me.path = null; me.still = 0; me.avoid.clear();
    me.gave = { here, n: me.gave?.here === here ? me.gave.n + 1 : 1 };
    console.log(`  B at ${s.map} (${s.x},${s.y}): the partner is on the next tile (${nextTile.x},${nextTile.y}) of the way, gives way`);
  }
  if (me.detour > ctx.tick) {
    // away on this map only (the way back through a warp is no step aside); once there the detour is over, or the finder is
    // asked for a way to a goal already met and answers with none
    const away = (t) => t.map === me.from.map && Math.abs(t.x - me.from.x) + Math.abs(t.y - me.from.y) >= 2;
    if (s.map !== me.from.map || away(s)) { me.detour = 0; me.path = null; } else goal = away;
  }
  let i = me.path && me.pathId === id && ctx.tick < me.replanAt ? me.path.findIndex((st) => st.from.map === s.map && st.from.x === s.x && st.from.y === s.y) : -1;
  if (me.still >= 6 && i >= 0) { // something is in the way: keep off that tile for a while
    const t = me.path[i].to;
    const land = world.maps.get(s.map), edge = s.x === 0 || s.y === 0 || s.x === land.w - 1 || s.y === land.h - 1; // (two may share a warp's tile)
    if (edge && askSeam(ctx, k, s, t, mate)) console.log(`  ${k ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}): the partner is on the only tile into ${t.map}, both make room`);
    me.avoid.set(`${t.map},${t.x},${t.y}`, ctx.tick + 60);
    me.still = 0;
    i = -1;
  }
  if (i >= 0 && live.some((o) => o.x === me.path[i].to.x && o.y === me.path[i].to.y && me.path[i].to.map === s.map)) i = -1;
  if (i < 0) {
    const shown = await flagBits(e), cache = new Map();
    const of = (mapKey) => {
      let v = cache.get(mapKey);
      if (!v) {
        v = occupied(world.maps.get(mapKey), { live: mapKey === s.map ? live.filter((o) => o.map === mapKey) : [], shown: (o) => !o.flag || !shown(o.flag) });
        cache.set(mapKey, v);
      }
      return v;
    };
    // a tree the team can cut is a way; a map the leg keeps off (a gate that turns the player back) is a wall
    const tree = (m, x, y) => trees(m).some((o) => o.x === x && o.y === y);
    const blocked = (m, x, y) => (of(m).tiles.has(`${x},${y}`) && !tree(m, x, y) && !ball(m, x, y)) || me.shut?.has(m) || (me.avoid.get(`${m},${x},${y}`) ?? 0) > ctx.tick;
    const cost = (t) => (tree(t.map, t.x, t.y) ? 20 : 0) + (ball(t.map, t.x, t.y) ? 30 : 0) + (!fight && of(t.map).sight.has(`${t.x},${t.y}`) ? 40 : 0) + (!want.grind && isGrass(world, world.maps.get(t.map), t.x, t.y) ? 1 : 0);
    const m = world.maps.get(s.map), elev = m.elev[s.y * m.w + s.x] ?? 0;
    const start = { map: s.map, x: s.x, y: s.y, z: elev === 15 ? 0 : elev };
    const surf = can(MOVE.surf) && s.has(0x824); // the field move asks for Koga's badge (FireRed's flag)
    me.path = findPath(world, start, goal, { blocked, cost, surf });
    // nothing free: the other player may be in a narrow place. Plan through them before planning through anyone else, or
    // the way goes into somebody who never moves (a beaten trainer in a corridor of Mt. Moon)
    // and a partner passing by (on the way to the tree they are cutting) is no reason for a long way round
    // (not for one leaving the map to cut a tree again: the partner stays at it, and no way leads through them)
    const through = !want.reload && mate?.map === s.map ? findPath(world, start, goal, { blocked: (m, x, y) => blocked(m, x, y) && !(m === mate.map && x === mate.x && y === mate.y), cost, surf }) : null;
    if (through && through.length + PAST_MATE < (me.path?.length ?? Infinity)) me.path = through;
    // then what stands on this map alone (whoever is far off may have moved by the time the way gets there)
    me.path ??= findPath(world, start, goal, { blocked: (m, x, y) => (m === s.map ? blocked(m, x, y) : !!me.shut?.has(m)), cost, surf });
    me.path ??= findPath(world, start, goal, { cost, surf });
    if (want.far) me.path ??= findPath(world, start, (t) => t.map === want.far, { blocked, cost, surf });
    if (!me.path && me.seen?.size > 1) for (const key of me.seen.keys()) if (key !== s.map) me.seen.delete(key); // no way with what is remembered
    // too far to join on foot without a tree: this player keeps to its own goal, whose way is the cutter's
    if (join && (me.path?.length ?? Infinity) > JOIN_MAX) {
      me.ownWay = ctx.tick + 300; me.path = null;
      console.log(`  ${k ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}): too far to join the partner at the tree, goes on its own way`);
      return { key: 0 };
    }
    // a tree given up for another way, unless that way is long: then this player waits at it after all
    if (me.shunTry) {
      // (a path through the tree given up is no other way: the finder walks through what it cannot get round, so the cutter is
      // called to this tree after all; and with a long way round, once a second wait at it brought nobody: the cutter may stand
      // at something further on that waits for this player)
      const throughIt = me.path?.some((t) => `${t.to.map} ${t.to.x},${t.to.y}` === me.shunTry);
      if (throughIt || (me.path?.length ?? Infinity) > JOIN_MAX) { me.shun.delete(me.shunTry); me.behindSince = ctx.tick; me.path = null; if (throughIt || me.waitedAt === me.shunTry) me.called = me.shunTry; me.waitedAt = me.shunTry; }
      else console.log(`  ${k ? 'B' : 'A'} at (${s.x},${s.y}): nobody comes to the tree at ${me.shunTry}, goes by another way`);
      const tried = me.shunTry;
      me.shunTry = null;
      if (!me.path) return { key: 0, waits: true, tried };
    }
    me.pathId = id;
    me.replanAt = ctx.tick + 40;
    i = 0;
  }
  if (!me.path?.length) {
    // what the finder saw, a few times: the tile under the player as the game holds it now and as the ROM has it
    if (me.noPath % 100 === 0) {
      const m = world.maps.get(s.map), rom = ctx.world.maps.get(s.map), i = s.y * m.w + s.x;
      console.log(`  NO PATH ${ctx.me.indexOf(me) ? 'B' : 'A'} to ${id} from ${s.map} (${s.x},${s.y}): behavior ${m.beh[i]} (ROM ${rom.beh[i]}), elevation ${m.elev[i]}, ${m.w}x${m.h}, ${m.beh.reduce((n, b, k) => n + (b !== rom.beh[k] || m.col[k] !== rom.col[k] ? 1 : 0), 0)} tiles not as in the ROM`);
    }
    me.noPath++;
    return { key: 0, noPath: true };
  }
  // the water to surf on, or a tree to cut, is the next tile: face it and ask with A (the yes/no is answered yes)
  const next = me.path[i];
  // (an object of this map: Radical Red's own Pokemon, walking behind its player, once stood where the tree had been and was asked for ever)
  // (nor is the partner, standing on that very tile once the tree is down)
  const treeOn = (st) => st.to.map === s.map && live.some((o) => o.lid !== PARTNER && o.map === s.map && o.x === st.to.x && o.y === st.to.y) && trees(s.map).some((o) => o.x === st.to.x && o.y === st.to.y);
  const atTree = treeOn(next);
  // the one who cannot cut stops short of a tree: in a passage one tile wide, whoever stands at it keeps the cutter out
  // standing there is meant, so the tile ahead is not one to keep off
  if (!can(MOVE.cut) && me.path.slice(i + 1, i + 3).some(treeOn)) {
    me.still = 0;
    const tree = me.path.slice(i + 1, i + 3).find(treeOn).to, at = `${s.map} ${tree.x},${tree.y}`;
    me.behindTree = tree;
    if (ctx.tick - me.behindLast > 30) me.behindSince = ctx.tick; // gone and back again: a new wait
    me.behindLast = ctx.tick;
    // the cutter stands still too: at a tree, or at something that does not answer without this player
    const held = () => [ctx.me[1 - k].treeWait?.tick, ctx.me[1 - k].atSpot].some((t) => t !== undefined && ctx.tick - t < 10);
    if (me.behind !== at) { me.behind = at; me.behindSince = ctx.tick; console.log(`  ${k ? 'B' : 'A'} at (${s.x},${s.y}) waits behind the tree at ${at}`); }
    // the two ways may part: the one who cuts went by another tree
    else if (ctx.tick - me.behindSince > (held() ? BOTH_WAIT : TREE_WAIT) &&
      !(mate?.map === s.map && Math.abs(mate.x - s.x) <= 6 && Math.abs(mate.y - s.y) <= 4)) {
      // the cutter is through with the leg, or stands at another tree waiting for this one: no other way is tried, it is called back to this tree
      if (me.called === at || ctx.me[1 - k].over || held()) me.called = at;
      else { (me.shun ??= new Set()).add(at); me.shunTry = at; me.path = null; me.behindSince = ctx.tick; }
    }
    if (me.called === at) me.calls = { map: s.map, x: s.x, y: s.y, tree, tick: ctx.tick };
    return { key: 0, waits: true };
  }
  if (next.surf || atTree) {
    me.still = 0;
    // a tree falls in the partner's game only while their game has it loaded (near enough to be on their screen): whoever
    // can cut waits for the other to come up, and the other for it
    // (and out of its bag: felled meanwhile, with the cutter gone from the map before it closes, the tree stays up over there)
    const near = !!mate && mate.map === s.map && Math.abs(mate.x - s.x) <= 6 && Math.abs(mate.y - s.y) <= 4 && mate.free !== false;
    // one walking back to its partner fells the trees on the way alone: nobody else is to come by them
    // nor is one on another map who has said it is too far to come, or is through with the leg: its game loads this map anew
    // (Radical Red, where both cut: each takes its own tree down, and the other may well be past it already)
    const alone = (RR && mateCuts) || (mate?.map !== s.map && (ctx.me[1 - k].ownWay > ctx.tick || !!ctx.me[1 - k].over));
    if (atTree && ((!near && !answer && !alone) || !can(MOVE.cut))) {
      if (can(MOVE.cut)) me.treeWait = { map: s.map, x: s.x, y: s.y, tick: ctx.tick };
      // the one who cannot cut stands right at the tree (it got there before anyone knew who cuts), maybe in a gap one tile wide with
      // the cutter behind: a partner on a tile of their own is solid, so the cutter backs off and this one comes out, as people do
      else if (mateCuts && mate?.map === s.map && !(me.detour > ctx.tick)) {
        const them = ctx.me[1 - k];
        them.room = { until: ctx.tick + 40, map: s.map, x: s.x, y: s.y };
        me.detour = ctx.tick + 30; me.from = { map: s.map, x: s.x, y: s.y }; me.path = null; me.avoid.clear();
        console.log(`  ${k ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}) stands in the cutter's way at the tree: both back off`);
      }
      return { key: 0, waits: true };
    }
    const cut = `${s.map} ${next.to.x},${next.to.y}`;
    if (atTree && me.cut !== cut) { me.cut = cut; console.log(`  ${k ? 'B' : 'A'} cuts the tree at ${cut}, the partner at ${mate?.map} (${mate?.x},${mate?.y})`); }
    return { key: facing !== next.dir ? KEY[next.dir] : ctx.tick % 2 ? KEY.A : 0 };
  }
  if (next.to.map === s.map && ball(s.map, next.to.x, next.to.y) && live.some((o) => o.x === next.to.x && o.y === next.to.y)) {
    me.still = 0;
    return { key: facing !== next.dir ? KEY[next.dir] : ctx.tick % 2 ? KEY.A : 0 };
  }
  // The drawn partner is solid until the mod sees the d-pad held towards it, so the first frame of a press bumps (a walk
  // in place, longer than a tap): into that drawing the key is held, as a person holds it, never tapped
  const drawn = passable && next.to.map === s.map && all.some((o) => o.lid === PARTNER && o.x === next.to.x && o.y === next.to.y);
  return { key: KEY[next.dir], hold: drawn };
}

// One battler as the game in hand knows it. The game that joined a pair battle fills no gBattleMons: there it is read from
// the parties, which are kept up to date (types and ability from the species, as the game's own would be at the start)
async function fighter(e, b, kept) {
  if (kept) {
    const f = await e.rr(MONS + b * BM.bytes, BM.bytes), u = (o) => f.readUInt16LE(o);
    return { b, species: u(BM.species), hp: u(BM.hp), maxHp: u(BM.hp + 4), level: f[BM.hp + 2], atk: u(2), def: u(4), spa: u(8), spd: u(10), types: [f[TYPES], f[TYPES + 1]], ability: f[0x20] };
  }
  const slot = await e.r16(sym('gBattlerPartyIndexes') + 2 * b), pos = await e.r8(sym('gBattlerPositions') + b);
  if (slot >= 6) return { b, species: 0, hp: 0, maxHp: 0 };
  const m = await e.rr((pos & 1 ? sym('gEnemyParty') : PLAYER_PARTY) + 100 * slot, 100), u = (o) => m.readUInt16LE(o);
  const species = u(32);
  if (!species) return { b, species: 0, hp: 0, maxHp: 0 };
  const info = await e.rr(sym('gSpeciesInfo') + 28 * species, 28);
  const ability = m.readUInt32LE(72) >>> 31 ? info[26] : info[(m[0] & 1) && info[23] ? 23 : 22];
  return { b, species, hp: u(86), maxHp: u(88), level: m[84], atk: u(90), def: u(92), spa: u(96), spd: u(98), types: [info[6], info[7]], ability };
}

// The attack a wild Pokemon that is wanted is weakened with, by this game's own battle data, or null: the ball then
async function softest(e, i) {
  const me = await fighter(e, i, true), foe = await fighter(e, 1, true), own = await e.rr(MONS + i * BM.bytes, BM.bytes);
  if (me.hp * 2 < me.maxHp) return null;
  const moves = [0, 1, 2, 3].map((n) => ({ n, id: own.readUInt16LE(BM.moves + 2 * n), pp: own[BM.pp + n] })).filter((m) => m.id);
  return soften(moves, me, foe, (id) => MOVES_OF[id]?.[2] === 1);
}

// Radical Red: a place of either party as a plan of the turn wants it (walk-plan.mjs). Both games read the parties and not their
// own battle's data: the two get to the same plan, as two players who talk to each other
async function inParty(e, base, slot) {
  const m = await e.rr(base + 100 * slot, 100), u = (o) => m.readUInt16LE(o), species = u(32);
  if (!species) return null;
  const info = await e.rr(sym('gSpeciesInfo') + 28 * species, 28);
  return { pid: m.readUInt32LE(0), species, item: u(34), level: m[84], hp: u(86), maxHp: u(88), atk: u(90), def: u(92), spe: u(94), spa: u(96), spd: u(98), types: [info[6], info[7]],
    ability: m.readUInt32LE(72) >>> 31 ? info[26] : info[(m[0] & 1) && info[23] ? 23 : 22], weight: weightOf(species), hidden: hiddenType(m.readUInt32LE(72)),
    moves: [0, 1, 2, 3].filter((n) => m[52 + n]).map((n) => u(44 + 2 * n)).filter(Boolean) };
}
// As it stands once Mega Evolved, where it holds its stone: the new form's types, ability and stats at its level. `plain` is it without,
// for when another of the party does it first: once in a battle and no more. With a Venusaur evolved, a Metagross that holds its stone
// too was sent four times against Yveltal as if it still could, half as fast as thought and a quarter weaker
async function megaOf(e, p, me = {}) {
  const [stone, form] = rr41.MEGA.get(p.species) ?? [];
  if (!stone || p.item !== stone || (me.evolved && me.evolved !== p.species)) return p;
  const at = sym('gSpeciesInfo'), was = await e.rr(at + 28 * p.species, 28), now = await e.rr(at + 28 * form, 28);
  const more = (k) => Math.floor((2 * (now[k] - was[k]) * p.level) / 100);
  return { ...p, atk: p.atk + more(1), def: p.def + more(2), spe: p.spe + more(3), spa: p.spa + more(4), spd: p.spd + more(5), types: [now[6], now[7]], ability: now[22], weight: weightOf(form), plain: p };
}
const FORMS = new Set([...rr41.MEGA.values()].map(([, form]) => form));
// A place of the foe's party in a battle the two share. While a foe thinks of switching, the game that leads the battle keeps the other
// foe's three at no HP at all (own_half_only, patches/games/frlg.c), for the many frames the thinking takes, and that is when a player's
// menu opens: more than half of the pair's turns against the League were planned as if the second foe had already fallen. The game that
// joined is not touched, so one that has fallen in either is looked for in the other
async function foeIn(e, slot) {
  const at = sym('gEnemyParty'), f = await inParty(e, at, slot);
  if (f?.hp === 0 && (await e.r32(BATTLE_TYPE)) & BATTLE_MULTI) for (const g of GAMES) { const o = g === e ? null : await inParty(g, at, slot); if (o?.pid === f.pid && o.hp > 0) return o; }
  return f;
}
// The four that are out: [{ b, ...}], null for an empty place
async function sight(e) {
  const out = [], n = await e.r8(BATTLERS_COUNT);
  for (let b = 0; b < 4; b++) {
    const slot = b < n ? await e.r16(sym('gBattlerPartyIndexes') + 2 * b) : 6;
    const p = slot < 6 ? await (b & 1 ? foeIn(e, slot) : inParty(e, PLAYER_PARTY, slot)) : null;
    out.push(p && { ...p, b });
  }
  return out;
}
// The terrain and the room a battle's messages have told of
const heard = (me, text) => {
  me.field ??= {};
  if (/got weird/.test(text)) me.field.psychic = me.psychic = true;
  if (/weirdness/.test(text)) me.field.psychic = false;
  if (/[Gg]rass grew/.test(text)) me.field.grassy = true;
  if (/grass disappeared/.test(text)) me.field.grassy = false;
  if (/twisted/.test(text)) me.field.room = true;
  if (/dimensions returned/.test(text)) me.field.room = false;
  return me.field;
};
// How many turns each of those out has been there already (First Impression only works in the first): told by the picture of the
// battle having changed since the last menu, for the game that joined keeps no turn count of its own
function staying(me, all) {
  const now = all.map((p) => (p ? `${p.pid}:${p.hp}` : '')).join(' ');
  if (me.outSince?.now !== now) me.outSince = { now, turns: new Map(all.filter(Boolean).map((p) => [p.pid, me.outSince?.turns.has(p.pid) ? me.outSince.turns.get(p.pid) + 1 : 0])) };
  return all.map((p) => p && { ...p, turns: me.outSince.turns.get(p.pid) });
}
// One of those out as it stands: its stats with the changes the battle has made to them, and the turns it will sleep, read where the
// game keeps them. A foe's Bulk Up or Nasty Plot is told on the screen, and planning as if it had not been cost the pair whole
// battles (a Marshadow twice as hard as thought). The game that joined a shared battle does not keep them, so whichever of the two
// games holds this one is read. `fresh` is it without them, for when it leaves
let GAMES = [];
async function now(e, p) {
  if (!p) return p;
  for (const g of [e, ...GAMES]) {
    const f = await g.rr(MONS + p.b * BM.bytes, BM.bytes);
    // (a Ditto's place in the party goes on saying Ditto: what it has become, with its moves, is only in the battle's own data)
    const became = p.ability === IMPOSTER && f.readUInt16LE(BM.species) !== p.species && f.readUInt16LE(BM.species) > 0;
    if ((!became && f.readUInt16LE(BM.species) !== p.species) || f.readUInt16LE(BM.hp) !== p.hp) continue;
    if (became) p = { ...p, species: f.readUInt16LE(BM.species), atk: f.readUInt16LE(2), def: f.readUInt16LE(4), spe: f.readUInt16LE(6), spa: f.readUInt16LE(8), spd: f.readUInt16LE(10), types: [f[TYPES], f[TYPES + 1]], ability: f[0x20],
      moves: [0, 1, 2, 3].map((n) => f.readUInt16LE(BM.moves + 2 * n)).filter(Boolean), weight: weightOf(f.readUInt16LE(BM.species)) };
    const stage = (n, v) => { const s = Math.max(-6, Math.min(6, f[BM.stages + n] - 6)); return (v * (2 + Math.max(0, s))) / (2 - Math.min(0, s)); };
    const { atk, def, spe, spa, spd } = p;
    return { ...p, atk: stage(1, atk), def: stage(2, def), spe: stage(3, spe), spa: stage(4, spa), spd: stage(5, spd), sleep: f[BM.status1] & 7, fresh: { atk, def, spe, spa, spd } };
  }
  return p;
}
// The joint plan's move for battler `i`: { n: the move's slot, target } or null when it has none
async function planned(e, i, me, moves) {
  // (alone against a trainer of one's own, there is one on each side)
  const all = staying(me, await sight(e)), ours = (await e.r8(BATTLERS_COUNT)) > 2 ? [all[0], all[2]] : [all[0]], foes = [all[1], all[3]].filter(Boolean), mine = i >> 1;
  // one that Mega Evolves before the pair's eyes is remembered as what it became: the next try is planned against that
  for (const f of foes) { const n = me.six?.findIndex((x) => x.pid === f.pid && x.species !== f.species) ?? -1; if (n >= 0) me.six[n] = { ...f, hp: f.maxHp }; }
  if (ours.some((p) => !p) || !foes.length || !(ours[mine].hp > 0)) return null;
  ours[mine] = { ...ours[mine], moves: moves.filter((m) => m.pp).map((m) => m.id) };
  for (const l of [ours, foes]) for (const [n, p] of l.entries()) l[n] = await now(e, p);
  const own = ours.length === 1 ? await solo(e, Object.assign(me, { switched: true, healedLast: true })) : null;
  const best = own?.kind === 'attack' ? { acts: [{ id: own.id, target: 0 }] } : plan(ours, foes, PLAN_OF, me.field ?? {}), act = best?.acts[mine];
  if (!act?.id) return null;
  const move = moves.find((m) => m.id === act.id);
  return move ? { n: move.n, target: act.target === null ? (foes.find((f) => f.hp > 0) ?? foes[0]).b : foes[act.target].b } : null;
}
// The pid of the one worth sending out against the foes standing: of the own three, and of the partner's when none of them is left
// (the six are a common reserve); null when there is none
async function sendOut(e, me) {
  const all = await sight(e), foes = await Promise.all(all.filter((f) => f && f.b & 1).map((f) => now(e, f))), out = me.out ?? [], bench = [];
  for (let slot = 0; slot < 6; slot++) { const p = await inParty(e, PLAYER_PARTY, slot); if (p?.hp > 0 && !out.includes(p.pid)) bench.push(p); }
  const own = bench.filter((p) => me.own?.includes(p.pid));
  if (me.evolved) me.evolved = true; // (it has fallen or gone: brought back to its feet it does not do it again)
  // (alone, the battle's own rule: the one with which what is left goes best, not the one with the best first blow)
  if (foes.length === 1 && me.field?.full && (await e.r8(BATTLERS_COUNT)) <= 2) {
    const rest = [], met = me.met?.get(me.foe) ?? new Set();
    for (const slot of met) { const f = await inParty(e, sym('gEnemyParty'), slot); if (f?.hp > 0 && f.pid !== foes[0].pid) rest.push(f); }
    return relief(await Promise.all(bench.map((p) => megaOf(e, p, me))), foes[0], rest, PLAN_OF, me.field)?.pid ?? null;
  }
  return nextOut(own.length ? own : bench, foes, PLAN_OF, me.field ?? {})?.pid ?? null;
}

// After a battle lost together: the threes that do best on paper against the six that won, with those hitting up to 1.8 times as
// hard, as two players who have seen them would settle before going in again. The species for this player, the lead first, or null
const lost = (ctx, me) => { const was = ctx.lessons?.get(me.foe); return !was ? 0 : was.lost + (was.threes ? 1 : 0); };
// (the trainer about to be fought: the second player is asked for its three before its own game knows who it is, with the number
// of an earlier one still there, and hears it from the partner who is talking to them)
const foeAhead = async (ctx, me, e) => (OPPONENT === null ? 0 : (me === ctx.me[1] && talking(ctx.me[0]) ? ctx.d.A : e).r16(OPPONENT));
async function lessons(ctx, me, e) {
  const lesson = ctx.lessons?.get(await foeAhead(ctx, me, e));
  if (!lesson) return null;
  if (!lesson.threes) {
    const teams = [];
    for (const g of [ctx.d.A, ctx.d.B]) { const t = []; for (let slot = 0; slot < 6; slot++) { const p = await inParty(g, PLAYER_PARTY, slot); if (p && p.level >= 30) t.push({ ...await megaOf(g, p), hp: p.maxHp }); } teams.push(t); }
    const best = choose(teams[0], teams[1], lesson.six, PLAN_OF, { ...me.wary, psychic: lesson.psychic, hail: lesson.hail }, lesson.lost);
    lesson.threes = [best.a.map((p) => p.species), best.b.map((p) => p.species)];
    console.log(`  the threes for the next try, on paper: A ${lesson.threes[0]}; B ${lesson.threes[1]} (${best.value.toFixed(2)})`);
  }
  return lesson.threes[ctx.me.indexOf(me)];
}

// The slot of the attack that does most to the foes still standing, by type (a lone starter that keeps tackling, or uses Razor Leaf on
// poison types, loses to Mt. Moon's trainers); null where the hack's battle structure is not the engine's own
const TYPES = 0x21;
async function foeTypes(e) {
  if (BM.pp !== 0x24 || BATTLERS_COUNT === null) return null;
  const n = await e.r8(BATTLERS_COUNT), foes = [];
  for (const i of [1, 3]) {
    if (i >= n) continue;
    const f = await e.rr(MONS + i * BM.bytes, BM.bytes);
    if (f.readUInt16LE(BM.species) && f.readUInt16LE(BM.hp)) foes.push([f[TYPES], f[TYPES + 1]]);
  }
  return foes;
}

// A leg that tells its battles (`leg.tell`): each move as it is chosen, with the HP of the one that plays it and of the foes
// (from gBattleMons, which the game that joined a shared battle does not keep)
async function tellMove(e, me, i, move) {
  const mon = async (at) => `${await e.r16(MONS + at * BM.bytes + BM.species)}:${await e.r16(MONS + at * BM.bytes + BM.hp)}`;
  const n = BATTLERS_COUNT === null ? 2 : await e.r8(BATTLERS_COUNT), foes = [];
  for (let at = 1; at < n; at += 2) foes.push(await mon(at));
  const line = `plays ${move?.id} pp ${move?.pp} | own ${await mon(i)} | foes ${foes.join(' ')}`;
  if (line !== me.told) console.log(`  ${e.name} ${(me.told = line)}`);
}

async function roster(e, at) {
  const b = await e.rr(at, 600);
  return [0, 1, 2, 3, 4, 5].map((i) => [b.readUInt16LE(i * 100 + 32), b[i * 100 + 84]]).filter(([sp]) => sp).map(([sp, l]) => `${sp}:L${l}`).join(' ') || '-';
}

// The member of the party whose nickname a battle's message carries, with its types, or null
async function named(e, text) {
  for (let slot = 0; slot < Math.min(await e.r8(PLAYER_PARTY_COUNT), 6); slot++) {
    const name = decode(await e.rr(PLAYER_PARTY + slot * 100 + 8, 10));
    if (!name || !text.includes(name)) continue;
    const { species } = await partyMon(e, slot), info = await e.rr(sym('gSpeciesInfo') + 28 * species, 28);
    return { slot, types: [info[6], info[7]], raise: RR ? rr41.RAISE.get(species) : null };
  }
  return null;
}

// The battle's key: A all the way; in the move list the cursor first goes to the move wanted
async function battleKey(ctx, e, inBattle, prefer, me, flee) {
  if (ctx.tick % 2) return 0;
  // with more than three in the party, a battle the two fight together asks each for its three: the native choose screen
  if ((await cb2(e)) === (sym('CB2_UpdatePartyMenu') | 1)) {
    const pm = await e.rr(sym('gPartyMenu'), 20);
    if ((pm[8] & 0x0f) === 4) { // PARTY_MENU_TYPE_CHOOSE_HALF
      const picked = [...(await e.rr(sym('gSelectedOrderFromParty'), 3))].filter(Boolean);
      // Radical Red by keys: the three highest standing ones of the party, not the first the cursor meets (a hatched egg,
      // thirty levels under the rest, went in the place of the starter)
      if (RR && !HELP) {
        const team = [];
        for (let slot = 0; slot < Math.min(await e.r8(PLAYER_PARTY_COUNT), 6); slot++) team.push({ slot, ...await partyMon(e, slot) });
        // (`against` by the trainer, then by the room, and it stays after a loss: the threes that `lessons` put in its place, by a
        // paper that plays both sides without chance, won 2 battles of 8 where the leg's own had won 22 of 33)
        // the leg's own choice for this player (`leg.first`, a species or several) goes ahead of the levels, in its order:
        // the first one picked leads
        const wanted = me.against?.[await foeAhead(ctx, me, e)] ?? me.against?.[me.pos?.map] ?? await lessons(ctx, me, e) ?? [me.first ?? []].flat(), rank = (m) => (wanted.includes(m.species) ? wanted.indexOf(m.species) : wanted.length);
        const best = team.filter((m) => m.hp > 0).sort((a, b) => rank(a) - rank(b) || b.level - a.level).slice(0, 3).map((m) => m.slot);
        const next = best.find((slot) => !picked.includes(slot + 1));
        const said = `${await foeAhead(ctx, me, e)}: ${best.map((slot) => team[slot].species)}`;
        if (me.said !== said) console.log(`  ${e.name} brings against ${me.said = said}`);
        if (next === undefined || picked.length >= best.length) return pm[9] === 6 ? KEY.A : KEY.DOWN;
        // the same cursor and picks for long: a member's own menu was left open, and B closes it
        const still = `${pm[9]} ${picked}`;
        me.held = me.held?.at === still ? { at: still, n: me.held.n + 1 } : { at: still, n: 0 };
        if (me.held.n % 10 === 9) return KEY.B;
        if (pm[9] === next) return KEY.A;
        // two columns: DOWN stays in the left one
        return pm[9] < 6 && (pm[9] & 1) !== (next & 1) ? (pm[9] & 1 ? KEY.LEFT : KEY.RIGHT) : KEY.DOWN;
      }
      // all picked: DOWN to OK (slot 6). A anywhere else opens a picked one's menu and its summary, for ever
      if (picked.length >= Math.min(await e.r8(PLAYER_PARTY_COUNT), 3)) return pm[9] === 6 ? KEY.A : KEY.DOWN;
      return Bot.prototype.partyKey.call((me.picker ??= {}), { slot: pm[9], picked, n: await e.r8(PLAYER_PARTY_COUNT) });
    }
    // Radical Red, a fainted Pokemon to replace: A A sends out what the cursor is on, B B closes a refusal, then one step of
    // the cursor. The menu's slot layout differs between a battle alone and a shared one, and a fixed cycle of steps can miss a
    // column for ever: the steps are scattered (the same ones in every run), so every place is reached
    if (RR && inBattle) {
      const step = () => {
        me.scatter = (Math.imul(me.scatter ?? 1, 75) + 74) % 65537;
        return [KEY.UP, KEY.DOWN, KEY.LEFT, KEY.RIGHT][(me.scatter >> 8) & 3];
      };
      // on a fallen one (or off the party) the cursor moves on at once: pressing A there cost most of a battle's time.
      // Bounded, should the slot read not be the one drawn
      const at = pm[9], here = at < 6 ? await partyMon(e, at) : null, one = HELP ? null : await sendOut(e, me);
      const standing = here?.hp > 0 && (one === null || (me.tried ?? 0) > 15 || here.pid === one); // the one that does best against the foes standing; refused for long, any
      if (standing) me.passed = 0;
      else if ((me.forced ?? -1) % 6 === 5 || me.forced === undefined) { if ((me.passed = (me.passed ?? 0) + 1) < 60) return step(); }
      const i = (me.forced = (me.forced ?? -1) + 1);
      if (i % 6 === 0) me.tried = (me.tried ?? 0) + 1;
      if (process.env.WALK_BATTLE_LOG && i % 6 === 0) {
        const party = []; for (let slot = 0; slot < 6; slot++) { const m = await partyMon(e, slot); party.push(`${me.own?.includes(m.pid) ? '*' : ''}${m.species}:${m.hp}${m.pid === one ? '!' : ''}`); }
        console.log(`  ${e.name} sends out place ${at} (${here?.species}), passed ${me.passed}, the party ${party.join(' ')}, menu ${(await e.rr(sym('gPartyMenu'), 20)).toString('hex')}`);
      }
      if (i % 6 < 5) return [KEY.A, KEY.A, KEY.A, KEY.B, KEY.B][i % 6];
      return step();
    }
    // opened with the lead standing (a switch nobody needs): out of it. With the lead fallen, the next one that is not
    if ((await e.rr(PLAYER_PARTY + 86, 2)).readUInt16LE(0) > 0) return KEY.B;
    // B twice closes a refusal and its submenu, DOWN moves on, A twice picks: every slot is tried in turn
    return [KEY.B, KEY.B, KEY.DOWN, KEY.A, KEY.A][(me.swap = ((me.swap ?? -1) + 1) % 5)];
  }
  const text = inBattle && BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '';
  if (RR) { if (inBattle) { heard(me, text); await sky(e, me); } else { me.field = { ...me.wary }; me.outSince = null; me.healedLast = me.switched = false; } } // (an item in the last turn of a battle is not one in the first of the next)
  // who is out, noted while no party screen is open: that screen puts the party in another order, and the places no longer match
  if (PLAN_OF && !HELP && inBattle && (await cb2(e)) === (A.BattleMainCB2 | 1)) {
    me.out = [];
    for (const b of [0, 2]) { const slot = await e.r16(sym('gBattlerPartyIndexes') + 2 * b); if (slot < 6 && (b === 0 || (await e.r8(BATTLERS_COUNT)) > 2)) me.out.push((await partyMon(e, slot)).pid); }
  }
  // a fifth move: taken over the weakest when it hits harder, else turned down (A all the way would put a status move over the
  // only attack and the battles would never end)
  // with the help, Radical Red's pass 1 turned every fifth move down
  if (me.catching && inBattle && CHOOSE_ACTION !== null && ACTION_CURSOR !== null && !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) {
    const thrown = await catchKey(e, me, { choose: CHOOSE_ACTION, cursor: ACTION_CURSOR, controllers: CONTROLLERS, mons: MONS, text, inBattle, weaken: MOVES_OF && ((i) => softest(e, i)) });
    if (thrown !== null) return thrown;
  }
  // with the Exp. Share any of the party may be the one learning: the message that names it says which moves are weighed
  if (RR && inBattle && /learn/.test(text)) me.learner = await named(e, text) ?? me.learner;
  const learning = inBattle && !(RR && HELP) ? await learnKey(e, RR, me, text) : null;
  if (learning !== null) return learning;
  // nor is the lead changed when a trainer is about to send the next one out
  if ((RR && HELP && /make +room/.test(text)) || /change +POK/.test(text)) return KEY.B;
  // The Safari Zone's battles: their menu is BALL, BAIT, ROCK, RUN, and A alone would catch until the party is full and the gifts
  // of the story (Lapras) go to the PC. The cursor is walked to RUN; B goes on with the messages and does nothing in that menu
  if (inBattle && flee && BATTLE_TYPE !== null && ACTION_CURSOR !== null && (await e.r32(BATTLE_TYPE)) & BATTLE_SAFARI) {
    const cur = await e.r8(ACTION_CURSOR);
    if (cur === 3) return KEY.A;
    return (me.safari = !me.safari) ? (cur < 2 ? KEY.DOWN : KEY.RIGHT) : KEY.B;
  }
  // out of a wild battle through RUN (action menu: 0 FIGHT, 1 BAG, 2 POKEMON, 3 RUN), as a player crossing a long cave does
  // a foe that holds its prey (Diglett's Arena Trap in its cave) is fought after a while instead
  if (inBattle && flee && CHOOSE_ACTION !== null && ACTION_CURSOR !== null && BATTLE_TYPE !== null && !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) {
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
      const cur = await e.r8(ACTION_CURSOR + i);
      if (me.inBattle >= 150) return cur & 1 ? KEY.LEFT : cur & 2 ? KEY.UP : KEY.A; // to FIGHT
      return cur === 3 ? KEY.A : cur < 2 ? KEY.DOWN : KEY.RIGHT;
    }
  }
  // Radical Red: the target asked for after the move; the cursor goes round to the foe the move was picked for
  if (inBattle && me.aim) {
    const at = (await e.r32(CONTROLLERS + 4 * me.aim.i)) & ~1;
    if (at !== (CHOOSE_MOVE & ~1)) {
      if (at !== (CHOOSE_ACTION & ~1) && me.aim.left-- > 0 && (await e.r8(sym('gMultiUsePlayerCursor'))) !== me.aim.target) return KEY.RIGHT;
      me.aim = null;
    }
  }
  // the bag left open in a battle (an item the walk could not use): A alone would open the item's menu for ever
  if (RR && inBattle && (await cb2(e)) === (sym('CB2_BagMenuRun') | 1)) return KEY.B;
  // the action cursor stays where an item taken from the bag left it: back to FIGHT before any A, which would open the bag
  // again and use whatever is first in it
  if (inBattle && CHOOSE_ACTION !== null && ACTION_CURSOR !== null) {
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
      const cur = await e.r8(ACTION_CURSOR + i);
      if (cur) return cur & 1 ? KEY.LEFT : KEY.UP;
    }
  }
  if (inBattle && CHOOSE_MOVE !== null && MOVE_CURSOR !== null) {
    const memory = (me.moves ??= new MoveMemory());
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_MOVE & ~1)) continue;
      const ask = offered(await e.rr(BUFFER_A + i * 0x200 + REQUEST.head, REQUEST.bytes));
      me.tried = 0;
      if (PLAN_OF && !HELP) { // whose Pokemon are this player's own, for the day one falls
        const half = await ownHalf(e, i), multi = (await e.r32(BATTLE_TYPE)) & BATTLE_MULTI;
        me.own = [];
        for (let slot = half; slot < (multi ? half + 3 : 6); slot++) me.own.push((await partyMon(e, slot)).pid);
      }
      const moves = memory.open(ask.moves, text);
      me.types = ask.types;
      if (!MOVES_OF) await moveTable(e);
      // few attacks left: back to a nurse before only the status moves remain
      if (moves.filter((m) => ATTACKS.includes(m.id) || strength(m.id, [], []) > 0).reduce((n, m) => n + m.pp, 0) < 8) me.healWanted = true;
      // Vine Whip and Bubble against rock; else Tackle, Scratch
      const order = prefer ? [345, 75, 22, 145, 55, 33, 10, 44] : [33, 10, 345, 75, 22, 145, 55, 44];
      // the foes are only known where gBattleMons is kept: the game that joined keeps none, and what it holds is an earlier
      // battle's
      const guest = BATTLE_TYPE !== null && ((await e.r32(BATTLE_TYPE)) & (BATTLE_LINK | BATTLE_MASTER)) === BATTLE_LINK;
      const kept = (RR || !guest) && (await e.r16(MONS + i * BM.bytes + BM.species)) === ask.species;
      // the game that joined keeps no foes: both players see the same ones, so the host's are taken (read a moment ago, in this
      // battle), else the hardest-hitting attack. Strength against a ghost does nothing, for good once Surf has no PP left
      const foes = kept && !MOVES_OF ? await foeTypes(e) : null;
      if (foes?.length) ctx.foes = { tick: ctx.tick, list: foes };
      const seenFoes = !kept && ctx.foes && ctx.tick - ctx.foes.tick < 30 ? ctx.foes.list : null;
      const blind = prefer ? null : bestAttack(moves, ask.types, seenFoes ?? [[]])?.n;
      // Radical Red: the move and the foe by damage, from whichever of the two ways this game knows the battle
      let pick = null, seen = null;
      if (MOVES_OF) {
        seen = [];
        for (let b = 0; b < 4; b++) seen.push(await fighter(e, b, kept));
        const near = seen.filter((f) => f.b & 1 && f.species && f.hp);
        const thought = !HELP && (await e.r32(BATTLE_TYPE)) & (BATTLE_MULTI | BATTLE_TRAINER);
        const soft = me.softer && moves.find((m) => m.id === me.softer.id);
        pick = (thought ? await planned(e, i, me, moves) : null) ?? (soft && { ...me.softer, n: soft.n }) ?? aim(moves, { ...seen[i], types: ask.types }, near, (id) => MOVES_OF[id]?.[2] === 1);
      }
      const inOrder = () => order.map((id) => moves.find((m) => m.id === id)).find(Boolean)?.n ?? moves[0]?.n ?? 0;
      const want = MOVES_OF ? pick?.n ?? inOrder() : (kept ? foes && bestAttack(moves, ask.types, foes)?.n : blind) ?? inOrder();
      const cur = await e.r8(MOVE_CURSOR + i);
      if ((cur & 1) !== (want & 1)) return want & 1 ? KEY.RIGHT : KEY.LEFT;
      if ((cur & 2) !== (want & 2)) return want & 2 ? KEY.DOWN : KEY.UP;
      // Radical Red's Mega Evolution: START in the move menu, once each time it opens, by the one that holds its stone
      if (RR && !HELP && !me.mega && rr41.MEGA.has(ask.species)) {
        me.mega = true;
        for (let slot = 0; slot < 6; slot++) { const m = await partyMon(e, slot); if (m.species === ask.species && m.item === rr41.MEGA.get(ask.species)[0]) { me.evolved ||= ask.species; return KEY.START; } }
      }
      const played = moves.find((m) => m.n === want);
      memory.press(played?.id ?? null, text);
      if (me.softer) { console.log(`  ${e.name} weakens ${seen?.[1]?.species} (${seen?.[1]?.hp}/${seen?.[1]?.maxHp}) with move ${played?.id}`); me.softened = (me.softened ?? 0) + 1; me.softer = null; }
      me.medicine = false;
      me.healedLast = false;
      me.switched = false;
      if (pick) me.aim = { i, target: pick.target, left: 4 };
      if (process.env.WALK_BATTLE_LOG) {
        const all = seen ?? await Promise.all([0, 1, 2, 3].map((b) => fighter(e, b, true)));
        console.log(`  turn ${e.name} battler ${i}${kept ? '' : ' (from the parties)'}: move ${moves.find((m) => m.n === want)?.id}${pick ? ` at ${pick.target}` : ''} of ${moves.map((m) => `${m.id}/${m.pp}`).join(',')}; ${all.map((f) => `${f.species}:${f.hp}`).join(' ')}`);
      }
      if (me.tell) await tellMove(e, me, i, played);
      return KEY.A;
    }
    memory.away(text);
    me.mega = false;
  }
  return KEY.A;
}

// WALK_BATTLE_LOG=2: what a battle says, and every change of the HP on both sides as this game reads it, printed as it comes: which
// attack took how much from whom
async function transcript(e, me, used) {
  const text = BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)).trim() : '';
  const side = [];
  for (let b = 0; b < 4; b++) { const f = await fighter(e, b, (await e.r16(MONS + b * BM.bytes + BM.species)) !== 0); side.push(`${f.species}:${f.hp}`); }
  const hp = side.join(' ');
  if (text !== me.heard || hp !== me.tally) console.log(`   ${e.name} ${Math.round(used / 60)} | ${hp} | ${text !== me.heard ? text : ''}`);
  me.heard = text; me.tally = hp;
}

// In a battle the two fight together the party holds both teams, three slots each, and the joined player's are the last three:
// where this battler's own start. By the battler and not by what stands there: the six are one common reserve by the mod's design,
// so a Roar, or a player with none left, puts one of the partner's there, and whoever holds the place commands it
const ownHalf = async (e, i) => ((await e.r32(BATTLE_TYPE)) & BATTLE_MULTI && i >= 2 ? 3 : 0);

// Alone against a trainer (the rival of Route 22, the Champion): what `alone` says of the battle as it stands, or null when it is
// not one. The foe's stat changes, its sleep and this one's are read where the game keeps them; of its party only those already
// seen out count, in this battle or in one lost before
async function solo(e, me) {
  const [self, foe] = staying(me, await sight(e));
  if (!self || !foe || !(self.hp > 0) || !(foe.hp > 0)) return null;
  if (FORMS.has(self.species)) me.evolved = true;
  const met = ((me.met ??= new Map()).get(me.foe) ?? me.met.set(me.foe, new Set()).get(me.foe)), rest = [], bench = [];
  for (let slot = 0; slot < 6; slot++) {
    const f = await inParty(e, sym('gEnemyParty'), slot), p = await inParty(e, PLAYER_PARTY, slot);
    if (f?.pid === foe.pid) met.add(slot);
    else if (f?.hp > 0 && met.has(slot)) rest.push(f);
    if (p && p.pid !== self.pid) bench.push({ ...await megaOf(e, p, me), place: slot });
  }
  const have = new Map((await bagAll(e)).map(([, id, q]) => [id, q])), of = (...ids) => ids.find((id) => have.get(id) > 0);
  const items = !me.itemsOff && !me.healedLast && me.items, heal = items && of(ITEM.fullRestore, ITEM.maxPotion, ITEM.hyperPotion, ITEM.superPotion), revive = items && of(ITEM.maxRevive, ITEM.revive), cure = items && of(ITEM.fullHeal, ITEM.fullRestore);
  const act = alone(await now(e, await megaOf(e, self, me)), bench, await now(e, foe), rest, PLAN_OF, me.field ?? {}, { heal, revive, cure, gives: heal === ITEM.superPotion ? 60 : heal === ITEM.hyperPotion ? 120 : 999, switch: !me.switched });
  return act && { ...act, self, foe, item: { heal, revive, cure }[act.kind], place: act.who?.place };
}

// The pair's turn thought out together by the first of the two to be asked, and kept for the other: `together` (walk-plan.mjs) with
// what each has in the bag. A foe not seen yet is left out, but for a trainer who has already beaten them. Gives this player's own
// part of it when that is not an attack, or null (the attacks are `planned`'s)
async function shared(ctx, e, me, k, i) {
  const all = staying(me, await sight(e)), out = [all[0], all[2]], foes = [all[1], all[3]], half = await ownHalf(e, i);
  if (out.some((p) => !p) || !foes.some((f) => f?.hp > 0) || me.itemsOff || !me.items) return null;
  const party = [], theirs = [], met = ((me.met ??= new Map()).get(me.foe) ?? me.met.set(me.foe, new Set()).get(me.foe)), known = ctx.lessons?.has(me.foe);
  for (let slot = 0; slot < 6; slot++) {
    const p = await inParty(e, PLAYER_PARTY, slot), f = await foeIn(e, slot);
    if (p) party.push({ ...await megaOf(e, p), place: slot });
    if (foes.some((x) => x && x.pid === f?.pid)) met.add(slot);
    else if (f?.hp > 0 && (known || met.has(slot))) theirs.push(f);
  }
  const at = [...party.map((p) => p.hp), ...foes.map((f) => f?.hp ?? 0), ...[...out, ...foes].map((p) => p?.pid)].join();
  if (ctx.shared?.at !== at) {
    const stock = [{}, {}], own = [k === 0 ? i >> 1 : 1 - (i >> 1), k === 0 ? 1 - (i >> 1) : i >> 1]; // the side of the field of each player
    for (const n of [0, 1]) {
      const have = new Map((await bagAll(ctx.ems[n])).map(([, id, q]) => [id, q])), of = (...ids) => ids.find((id) => have.get(id) > 0), who = ctx.me[n], may = !who.healedLast && !who.itemsOff;
      const heal = may && of(ITEM.fullRestore, ITEM.maxPotion, ITEM.hyperPotion, ITEM.superPotion);
      stock[own[n]] = { heal, revive: may && of(ITEM.maxRevive, ITEM.revive), gives: heal === ITEM.superPotion ? 60 : heal === ITEM.hyperPotion ? 120 : 999, switch: !who.switched };
    }
    const mine = await Promise.all(out.map(async (p) => now(e, await megaOf(e, p)))), them = await Promise.all(foes.map((f) => now(e, f))), bench = [0, 1].map((n) => party.filter((p) => (p.place >= 3) === (n === 1) && !out.some((x) => x.pid === p.pid)));
    // (the picture the pair thinks over, to be thought over again outside the game)
    if (process.env.WALK_BATTLE_LOG > 2) console.log(`  PICTURE ${JSON.stringify({ foe: me.foe, out: mine, bench, foes: them, rest: theirs, field: me.field, stock })}`);
    ctx.shared = { at, stock, act: together(mine, bench, them.map((f) => f ?? { ...them.find(Boolean), hp: 0 }), theirs, PLAN_OF, me.field ?? {}, stock) };
  }
  const by = i >> 1, { acts, value } = ctx.shared.act ?? {}, act = acts?.[by];
  if (!act || (act.kind === 'switch' ? me.switched : me.healedLast)) return null;
  return { ...act, value, half, self: out[by], item: ctx.shared.stock[by][act.kind], foes: foes.map((f) => f?.species) };
}

// Radical Red: the one that is out stays until it falls, so one of the own three is sent out instead when it has no attack
// that does anything to any foe standing (Wonder Guard, a ghost against Normal and Fighting), or barely scratches them while
// another would about knock one out (Venusaur against Kingambit, a Fighting type waiting). The presses to run, or null
async function switchMacro(e, me, k, ctx) {
  if ((me.switched && ((await e.r8(BATTLERS_COUNT)) !== 2 || me.healedLast)) || CHOOSE_ACTION === null || ACTION_CURSOR === null || BATTLE_TYPE === null || !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) return null;
  for (let i = 0; i < 4; i++) {
    if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
    // alone against a trainer: the attack, the one to come in or the item that does best played to the end on paper
    if ((await e.r8(BATTLERS_COUNT)) === 2) {
      const act = await solo(e, me), who = `${k ? 'B' : 'A'}`;
      if (!act) return null;
      const cursor = () => e.r8(ACTION_CURSOR + i);
      if (act.kind === 'attack') { me.switched = me.healedLast = true; return null; } // (nothing more is thought of till the move is chosen)
      if (act.kind === 'switch') {
        me.switched = true;
        return switchInBattle(e, act.who, cursor, (sent) => console.log(`  ${who} ${sent ? 'sent out' : 'could not send out'} ${act.who.species} for ${act.self.species}, against ${act.foe.species} (${act.value.toFixed(1)})`));
      }
      me.healedLast = true;
      const on = act.who ?? act.self;
      return useInBattle(e, { item: act.item, species: on.species, pid: on.pid, slot: act.place }, cursor, (used, got) => console.log(`  ${who} ${used ? 'used' : `could not use (${got})`} item ${act.item} on ${on.species}, against ${act.foe.species} (${act.value.toFixed(1)})`));
    }
    if (me.items && (await e.r32(BATTLE_TYPE)) & BATTLE_MULTI) {
      const act = await shared(ctx, e, me, k, i), who = `${k ? 'B' : 'A'}`, cursor = () => e.r8(ACTION_CURSOR + i);
      if (!act) return null;
      if (act.kind === 'switch') {
        me.switched = true;
        return switchInBattle(e, act.who, cursor, (sent) => console.log(`  ${who} ${sent ? 'sent out' : 'could not send out'} ${act.who.species} for ${act.self.species}, against ${act.foes} (${act.value.toFixed(1)})`));
      }
      me.healedLast = true;
      const on = act.who ?? act.self;
      return useInBattle(e, { item: act.item, species: on.species, pid: on.pid, slot: on.place ?? act.half,
        seen: () => e.shot(join(OUT, `item-${me.battles}-${ctx.tick}-${who}.png`)).catch(() => {}) }, cursor, (used, got) => console.log(`  ${who} ${used ? 'used' : `could not use (${got})`} item ${act.item} on ${on.species}, against ${act.foes} (${act.value.toFixed(1)})`));
    }
    const kept = (await e.r16(MONS + i * BM.bytes + BM.species)) !== 0;
    const out = await fighter(e, i, kept), foes = [];
    for (const b of [1, 3]) { const f = await fighter(e, b, kept); if (f.species && f.hp) foes.push(f); }
    if (!foes.length) return null;
    // the share of its HP the foe it hurts most would lose
    const reach = (mon) => Math.max(0, ...mon.moves.flatMap((id) => foes.map((foe) => damage(id, mon, foe, MOVES_OF?.[id]?.[2] === 1) / (foe.maxHp || 1))));
    const team = [], half = await ownHalf(e, i);
    for (let slot = half; slot < Math.min(half + 3, 6); slot++) {
      const m = await partyMon(e, slot), at = await e.rr(PLAYER_PARTY + slot * 100, 100);
      if (!m.species) continue;
      const info = await e.rr(sym('gSpeciesInfo') + 28 * m.species, 28);
      team.push({ pid: m.pid, species: m.species, hp: m.hp, maxHp: at.readUInt16LE(88), level: m.level, atk: at.readUInt16LE(90), spa: at.readUInt16LE(96), types: [info[6], info[7]],
        moves: [0, 1, 2, 3].filter((n) => at[52 + n]).map((n) => at.readUInt16LE(44 + 2 * n)).filter(Boolean) });
    }
    const self = team.find((m) => m.species === out.species);
    if (!self) return null;
    const mine = reach(self), others = team.filter((m) => m !== self && m.species !== out.species && m.hp > 0);
    const next = mine === 0 ? others.find((m) => reach(m) > 0)
      : mine < 0.3 ? others.find((m) => m.hp * 3 > m.maxHp && reach(m) >= 0.9) : null;
    if (!next) return null;
    me.switched = true;
    return switchInBattle(e, next, () => e.r8(ACTION_CURSOR + i),
      (sent) => console.log(`  ${k ? 'B' : 'A'} ${sent ? 'sent out' : 'could not send out'} ${next.species} for ${out.species}, which can do little to ${foes.map((f) => f.species)}`));
  }
  return null;
}

// The healing items of a leg that uses them (`leg.items`), as a player does: in a trainer's battle when the one that is out is
// low, and between battles. The presses to run, or null when there is nothing to take out
async function itemMacro(e, me, k, battle, healAt = 0.35, alternate = false) {
  if (RR) return hackItemMacro(e, me, k, battle);
  if (me.itemFails >= 3) return null;
  const n = Math.min(3, await e.r8(PLAYER_PARTY_COUNT)), party = [];
  let cursor = null, out = null, bench = null;
  if (battle) {
    if (BM.pp !== 0x24 || PARTY_OUT === null || CHOOSE_ACTION === null || ACTION_CURSOR === null || BATTLE_TYPE === null || !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) return null;
    for (let i = 0; i < 4 && !out; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
      // from the party, not gBattleMons: the game that joined fills that one in no shared battle, and it never healed
      const at = await e.r16(PARTY_OUT + 2 * i), hp = await e.rr(PLAYER_PARTY + at * 100 + 86, 4);
      out = { hp: hp.readUInt16LE(0), maxHp: hp.readUInt16LE(2) };
      bench = () => fallenOnBench(e, at);
      cursor = () => e.r8(ACTION_CURSOR + i);
    }
    if (!out) return null;
    // in battle only the one that is out is healed: a shared battle's party list holds the partner's Pokemon too
    party.push(out);
  }
  for (let slot = 0; !battle && slot < n; slot++) {
    const hp = await e.rr(PLAYER_PARTY + slot * 100 + 86, 4);
    party.push({ hp: hp.readUInt16LE(0), maxHp: hp.readUInt16LE(2) });
  }
  const have = new Map((await bagAll(e)).map(([, id, q]) => [id, q]));
  // `alternate`: after a medicine comes an attack, or a foe that takes most of the HP with each hit is healed against for ever
  if (battle && alternate && me.medicine && out.hp) return null;
  let pick = pickItem(party, have, battle ? healAt : 0.6);
  // with the one out well, one of the bench that fell is brought back: a player with none standing is put out of the League
  // even when the pair wins
  let raise = false;
  if (!pick && battle && out.hp && !me.noRevive && have.get(ITEM.revive)) {
    const slot = await bench();
    if (slot !== null) { pick = { item: ITEM.revive, slot }; raise = true; }
  }
  if (!pick) return null;
  const done = (used) => {
    if (used && battle) me.medicine = true;
    if (!used && raise) me.noRevive = true;
    else if (!used) me.itemFails++; // never pressed round and round: after three the leg goes on without
    console.log(`  ${k ? 'B' : 'A'} ${used ? 'used' : 'could not use'} item ${pick.item} on party place ${pick.slot} ${battle ? 'in battle' : 'between battles'}`);
  };
  if (battle) return useInBattle(e, pick, cursor, done);
  return useInField(e, pick, async () => (await inOverworld(e)) && !(await e.r8(A.sLockFieldControls)), done);
}

// Radical Red's own: a battle's items are thought of with its turn (`solo`, `shared`), and all six are looked after between battles
// The next Rare Candy of a step that asks for levels (`candied`), the lowest of the party first so that nobody runs ahead. Null when
// nothing is left to raise, which ends the step (`fed`)
const RARE_CANDY = 68;
async function candyMacro(e, me, k, ctx, step) {
  if (me.feeding !== step) Object.assign(me, { feeding: step, capped: new Set() });
  const n = Math.min(step.candies.count, await e.r8(PLAYER_PARTY_COUNT)), to = step.candies.to(ctx, k), party = [];
  for (let slot = 0; slot < n; slot++) party.push({ slot, ...await partyMon(e, slot) });
  const mon = party.filter((m) => m.hp && m.level < to && !me.capped.has(m.pid)).sort((x, y) => x.level - y.level)[0];
  if (!mon && me.nursed === step) return null; // (on the way to the nurse)
  if (!mon) { me.fed = step; console.log(`  ${e.name} is through with its candies: ${party.map((m) => `${m.species}:L${m.level}`).join(' ')}, asked ${to}`); return null; }
  if (!(await bagAll(e)).some(([, id, q]) => id === RARE_CANDY && q)) return null; // (the bag is filled again in a moment)
  me.asked = null; me.learned = null; me.refused = null; me.forget = null;
  const answer = async (said) => {
    const text = menuAsk(said);
    if (/make +room/.test(text) && !me.asked) { me.asked = await cb2(e); me.learner = RR ? await named(e, text) ?? { slot: mon.slot, types: [], raise: rr41.RAISE.get(mon.species) } : me.learner; }
    if (!me.asked) return null;
    const key = await learnKey(e, RR, me, text);
    if (key !== null) return key;
    return /[Ss]top/.test(text) ? KEY.A : null;
  };
  return useCandy(e, { item: RARE_CANDY, slot: mon.slot }, { answer, say: async () => decode(await e.rr(STRVAR4, 200)),
    out: async () => (await inOverworld(e)) && !(await e.r8(A.sLockFieldControls)),
    done: (up, got) => {
      me.asked = null; me.forget = null; me.candies = (me.candies ?? 0) + (up > 0 ? 1 : 0);
      if (up <= 0 && (me.missed = (me.missed ?? 0) + 1) >= 2) { me.capped.add(mon.pid); me.missed = 0; } else if (up > 0) me.missed = 0;
      console.log(`  CANDY ${e.name}: species ${mon.species} L${mon.level} ${up > 0 ? `to L${mon.level + up}` : `not raised${got ? ` (${got})` : ''}`}, ${me.candies} used`);
    } });
}

async function hackItemMacro(e, me, k, battle) {
  if (me.itemsOff || (battle && RR && !HELP && BATTLERS_COUNT !== null && (await e.r8(BATTLERS_COUNT)) === 2)) return null; // (alone, `solo` decides)
  if (battle && RR && !HELP && BATTLE_TYPE !== null && (await e.r32(BATTLE_TYPE)) & BATTLE_MULTI) return null; // (`shared` does)
  // Radical Red: never two items in a row in a battle. A foe that takes back each potion at once had the last one standing
  // heal for ever, without one attack
  if (battle && RR && me.healedLast) return null;
  const party = [];
  let cursor = null, out = null, half = 0;
  if (battle) {
    if (BM.pp !== 0x24 || CHOOSE_ACTION === null || ACTION_CURSOR === null || BATTLE_TYPE === null || !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) return null;
    for (let i = 0; i < 4 && !out; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
      const mon = await fighter(e, i, !RR || (await e.r16(MONS + i * BM.bytes + BM.species)) !== 0);
      const at = await e.r16(sym('gBattlerPartyIndexes') + 2 * i);
      out = { species: mon.species, hp: mon.hp, maxHp: mon.maxHp, status: 0, ...(at < 6 && { pid: (await partyMon(e, at)).pid }) };
      cursor = () => e.r8(ACTION_CURSOR + i);
      half = await ownHalf(e, i);
      if (RR && !HELP) {
        // an attack that takes a good part of a foe is worth more than an item: the partner fights alone meanwhile
        const all = await sight(e), self = all[i], foes = all.filter((f) => f && f.b & 1 && f.hp > 0);
        if (self && options(self, foes, PLAN_OF, me.field ?? {}).some((o) => foes.some((f) => hit(o.id, PLAN_OF[o.id], self, f, me.field ?? {}) >= 0.4 * f.hp))) return null;
      }
    }
    if (!out) return null;
    party.push(out); // the party screen shows the one that is out first
  }
  // (between battles all six: any three of them may be the next ones chosen)
  const end = battle ? Math.min(half + 3, 6) : Math.min(RR ? 6 : 3, await e.r8(PLAYER_PARTY_COUNT));
  for (let slot = half; slot < end; slot++) {
    const hp = await e.rr(PLAYER_PARTY + slot * 100 + 86, 4);
    const { species, pid } = await partyMon(e, slot);
    // in battle only sleep, freeze and paralysis are worth a turn; outside it any condition is
    const status = (await e.r32(PLAYER_PARTY + slot * 100 + 80)) & (battle ? 0x67 : 0xff);
    if (out && species === out.species) { out.status = status; continue; }
    party.push({ pid, species, hp: hp.readUInt16LE(0), maxHp: hp.readUInt16LE(2), status });
  }
  const have = new Map((await bagAll(e)).map(([, id, q]) => [id, q]));
  const pick = pickItem(party, have, battle ? 0.35 : me.mend ?? 0.6);
  if (!pick) return null;
  pick.species = party[pick.slot].species;
  pick.pid = party[pick.slot].pid;
  const done = (used, got = '') => {
    // never pressed round and round: after the third in a row the leg goes on without (one alone may be a START press that a
    // message on the screen took)
    me.itemsMissed = used ? 0 : (me.itemsMissed ?? 0) + 1;
    if (me.itemsMissed === 3) me.itemsOff = true;
    if (battle) me.healedLast = true; // used or missed, the next turn is an attack
    console.log(`  ${k ? 'B' : 'A'} ${used ? 'used' : 'could not use'} item ${pick.item} on party place ${pick.slot} ${battle ? 'in battle' : 'between battles'}${used || !got ? '' : ` (${got})`}`);
  };
  if (battle) return useInBattle(e, pick, cursor, done);
  return useInField(e, pick, async () => (await inOverworld(e)) && !(await e.r8(A.sLockFieldControls)), done);
}

// The place on the party screen of one of this player's own that fell while another fights, or null. `at`: where the one
// that fights is in memory. In a shared battle the guest's three come after the host's, and the screen shows the one out, the
// partner's, then one's own bench; alone, the one out and then the bench. For a team of two, as the walk's is
async function fallenOnBench(e, at) {
  const shared = ((await e.r32(BATTLE_TYPE)) & BATTLE_MULTI) !== 0, first = shared && at >= 3 ? 3 : 0;
  const n = shared ? 3 : Math.min(6, await e.r8(PLAYER_PARTY_COUNT));
  for (let i = first; i < first + n; i++) {
    const hp = await e.rr(PLAYER_PARTY + i * 100 + 86, 4);
    if (i !== at && hp.readUInt16LE(2) && !hp.readUInt16LE(0)) return shared ? 2 : 1;
  }
  return null;
}

// What changes on a screen that is working
async function signature(e, s) {
  const parts = [s.map, s.x, s.y, s.cb2, await e.r32(SCRIPT_PTR), (await e.rr(STRVAR4, 80)).toString('hex')];
  if (!s.ow) {
    for (let i = 0; i < 4; i++) parts.push((await e.rr(MONS + i * BM.bytes + BM.hp, 2)).toString('hex'), await e.r32(CONTROLLERS + 4 * i));
    if (BATTLE_TEXT !== null) parts.push((await e.rr(BATTLE_TEXT, 60)).toString('hex'));
    // a replacement being picked: walking the cursor to a standing one is not a stuck screen
    parts.push(await e.r8(sym('gPartyMenu') + 9));
  }
  return parts.join();
}

class Stop extends Error {}

// A player free but standing on one tile for half a minute while the walk wants it elsewhere: what the walk, the game and
// the mod each say about it, once per tile, with a picture and a state of both games
async function standstill(ctx, leg, k, e, s, want, me) {
  const { facing, live } = await objects(e);
  const gate = await e.lua(GATE_LUA).catch((x) => x.message);
  const m = world.maps.get(s.map), near = (o) => Math.abs(o.x - s.x) <= 4 && Math.abs(o.y - s.y) <= 4;
  console.log(`  STANDSTILL [${leg.id}] ${e.name} ${posStr(s.p)} facing ${facing}: wants ${want?.id ?? (want ? 'grass' : 'nothing')}; going to ${me.pathId}; next ${JSON.stringify(me.path?.slice(Math.max(0, me.path.findIndex((t) => t.from.map === s.map && t.from.x === s.x && t.from.y === s.y))).slice(0, 3).map((t) => `${t.dir} ${t.to.map} ${t.to.x},${t.to.y}`) ?? null)}; at a tree ${JSON.stringify(ctx.me.map((q) => q.treeWait && `${q.treeWait.x},${q.treeWait.y} ${ctx.tick - q.treeWait.tick} ticks ago`))}; no path ${me.noPath}; avoided ${JSON.stringify([...me.avoid].filter(([, until]) => until > ctx.tick).map(([t]) => t))}`);
  const felled = await Promise.all([e, ctx.ems?.[1 - k]].filter(Boolean).map((p) => p.lua(FELLED_LUA).catch((x) => x.message)));
  console.log(`    obstacles (mine, mate's): ${felled.join(' | ')}`);
  console.log(`    ${gate}; on screen ${JSON.stringify(live.filter(near))}; warps ${JSON.stringify(m?.warps.filter(near))}; last text "${decode(await e.rr(STRVAR4, 120))}"`);
  // a hang shows a free player too: the processor is running the first words of the BIOS as Thumb code, where a call through an empty
  // function pointer lands, and the main loop never comes back
  const cpu = await e.lua(CPU_LUA).catch(() => '');
  const [pc, cpsr] = cpu.split(' ').map((v) => parseInt(v, 16)), hung = pc < 0x20 && (cpsr & 0x20) !== 0;
  // never over an earlier run's: those states are the evidence of what that run found
  let n = `stand-${++ctx.stands}-${leg.id}-${e.name}`;
  while (existsSync(join(OUT, `${n}.ss0`))) n += '-again';
  await e.shot(join(OUT, `${n}.png`)).catch(() => {});
  await e.save(join(OUT, `${n}.ss0`)).catch(() => {});
  if (hung) throw new Stop(`${e.name}'s game hangs at ${posStr(s.p)}: its processor is at ${cpu.split(' ')[0]}, in the BIOS (${n}.ss0)`);
}

async function playLeg(ctx, leg) {
  const { d } = ctx;
  const ems = ctx.ems = GAMES = [d.A, d.B];
  let used = 0, settled = 0;
  for (const m of ctx.me) { m.shun?.clear(); m.behind = null; m.waitedAt = null; }
  ctx.out = null; ctx.lostAt = 0; ctx.lived = 0; // set by a loss (`leg.regroup`: and the other comes out too)
  const shut = new Set((leg.avoid ?? []).map((n) => at.by(n).key));
  // (`wary`: how its battles are thought over, `field.apart`, `field.pack`, `field.blast` and `field.full` of walk-plan.mjs)
  // (`against`: trainer -> both players' threes, where one of the leg's trainers asks for others than `first`)
  for (const [k, me] of ctx.me.entries()) Object.assign(me, { items: !!leg.items, wary: leg.wary, first: leg.first?.[k], against: Object.fromEntries(Object.entries(leg.against ?? {}).map(([id, both]) => [id, both[k]])) });
  for (const me of ctx.me) Object.assign(me, { team: !!leg.team, shut, world: null, step: 0, boss: undefined, jam: 0, jamAt: null, aside: null, picked: false, temp: null, known: null, healed: false, atNurse: false, catching: null, bag: undefined, throws: 0, noBalls: false, macro: null, tries: 0, treeWait: null, party: null });
  // without WALK_HELP=1 the walk writes nothing in memory: every help a leg names is dropped
  if (!HELP) leg = { ...leg, beaten: null, boost: 0, unbeaten: null, unmark: null, held: null, won: null, concedes: 0, spotters: false };
  if (HELP && leg.team && !RR) { // Radical Red raises its trainers to the team's level: its help is given in the battles
    for (const [k, e] of ems.entries()) {
      for (const mon of await strengthen(e, RR)) console.log(`  [${leg.id}] ${mon.raised ? `HELP: ${'AB'[k]}'s Pokemon made strong by memory (level 100, high stats; its own moves)` : `${'AB'[k]}'s team`}: ${mon.text}`);
    }
  }
  for (const me of ctx.me) Object.assign(me, { path: null, still: 0, noPath: 0, visited: null, wait: null, losses: 0, crowned: false, titled: false, room: null, uncredited: null, fought: null, inBattle: 0, avoid: new Map(), changed: 0, foe: null, noted: -LOCK_LIMIT * 2, sig: '', wasBattle: false, itemFails: 0, noRevive: false, stated: false, itemsOff: false, itemsMissed: 0 });
  const trail = ctx.trail = [];
  if (leg.beaten) { // the trainer flags (FireRed's start at 0x500) of the named maps' trainers, in both games
    const rows = readFileSync(dataFile('pairs.lua'), 'utf8').matchAll(/^  \[(\d+)\] = .*\((\w+)\)$/gm);
    const ids = [...rows].filter((r) => leg.beaten.includes(r[2])).map((r) => Number(r[1]));
    for (const e of ems) for (const id of ids) await setFlag(e, 0x500 + id);
    console.log(`  [${leg.id}] SET BY MEMORY: trainers ${ids.join(' ')} (${leg.beaten.join(', ')}) marked beaten`);
  }
  if (leg.boost) for (const e of ems) await raise(e, leg);
  let leader = null;
  if (leg.unbeaten) { // the trainer a leader's own script fights (its trainerbattle command, 5C) is not beaten yet
    const boss = world.maps.get(at.gym).objects.find((o) => o.lid === leg.unbeaten), script = await d.A.rr(boss.script, 96);
    const i = script.indexOf(Buffer.from([0x5c, 0x01]));
    if (i < 0) throw new Stop('the leader\'s script holds no trainer battle where expected');
    leader = 0x500 + script.readUInt16LE(i + 2);
    console.log(`  [${leg.id}] SET BY MEMORY: the leader's trainer flag cleared in the gym until the badge`);
  }
  // the same for a trainer a leg names, on its map, for whoever has not got the badge that leg is after
  if (leg.unmark) console.log(`  [${leg.id}] SET BY MEMORY: trainer ${leg.unmark.trainer}'s flag cleared on its map until the badge`);
  if (leg.held) console.log(`  [${leg.id}] SET BY MEMORY: var 0x${(0x4000 + leg.held.idx).toString(16)} held at ${leg.held.value} on map ${leg.held.map}`);
  // one of the two stands for half a minute while the other goes ahead alone, as people do
  const lag = leg.ahead ? { k: random() < 0.5 ? 0 : 1, frames: 60 * 30 } : null;
  if (lag) console.log(`  [${leg.id}] ${ems[1 - lag.k].name} goes ahead alone`);
  let tiles = '', movedAt = used, pen = null;
  // (counted anew after each loss, as many as the leg allows: five runs of the League lost one after another are no walk that stands still)
  for (; used - (ctx.lostAt ?? 0) < leg.frames; used += TICK * 2, ctx.tick++) {
    const seen = [await look(d.A), await look(d.B)];
    for (const k of [0, 1]) { seen[k].partnerMap = seen[1 - k].map; seen[k].partnerY = seen[1 - k].y; }
    for (const k of [0, 1]) {
      if (!(RR && HELP && (leg.team || leg.strong)) || seen[k].ow || !(await rr41.battleStats(ems[k], A.gBattleMons, K.BM_BYTES))) continue;
      if (!ctx.me[k].stated) console.log(`  [${leg.id}] HELP: ${'AB'[k]}'s side given high stats by memory in its battles (HP and moves its own)`);
      ctx.me[k].stated = true;
    }
    // out of the field (a battle, the credits, a full-screen menu) nobody changes tile and nothing is wrong
    const now = seen.map((s) => `${s.map},${s.x},${s.y}`).join(' ');
    if (now !== tiles || seen.some((s) => !s.ow)) { tiles = now; movedAt = used; }
    else if (used - movedAt >= STALL) {
      for (const k of [0, 1]) { // what each still wants and where its way goes, before the leg ends
        const want = leg.done(ctx, k, seen[k]) ? null : leg.want(ctx, k, seen[k]);
        if (want) await standstill(ctx, leg, k, ems[k], seen[k], want, ctx.me[k]);
      }
      throw new Stop(`neither player changed tile for ${STALL / 60} s of game time: ${seen.map((s, k) => `${ems[k].name} at ${posStr(s.p)} ${s.free ? 'free' : 'locked'}, ${ctx.me[k].step ?? 0} steps done`).join('; ')}`);
    }
    // to and fro on a few tiles, both of them, is no headway either (one pressing on at a trainer that waits for a partner who is
    // waiting elsewhere): the leg ends with its evidence, long before its time is out
    const out = (at, t) => !at || !t.ow || at.map !== t.map || Math.abs(at.x - t.x) > PEN || Math.abs(at.y - t.y) > PEN;
    if (!pen || seen.some((t, k) => out(pen.at[k], t))) pen = { at: seen.map((t) => ({ map: t.map, x: t.x, y: t.y })), since: used };
    else if (used - pen.since >= PEN_TIME) {
      throw new Stop(`both players keep to the same few tiles for ${PEN_TIME / 3600} minutes of game time: ${seen.map((t, k) => `${ems[k].name} at ${posStr(t.p)}, ${ctx.me[k].step ?? 0} steps done`).join('; ')}`);
    }
    for (const k of [0, 1]) if (leg.held && seen[k].ow && seen[k].map === leg.held.map) await setVar(ems[k], leg.held.idx, leg.held.value);
    // cleared on the spot, not once at the start: a mark made by an earlier leg came back after the museum
    for (const k of [0, 1]) if (leader && seen[k].ow && seen[k].map === at.gym && !seen[k].badge) await clearFlag(ems[k], leader);
    if (leg.unmark) for (const k of [0, 1]) if (seen[k].ow && seen[k].map === at[leg.unmark.map] && !await flag(ems[k], leg.unmark.badge)) await clearFlag(ems[k], 0x500 + leg.unmark.trainer);
    // over for both in the Hall of Fame, or for one there with the other back from its own credits
    if (leg.ends && seen.every((s, k) => leg.ends(ctx, s) || (ctx.me[k].titled && s.free && !leg.inside(ctx, s)))) return used;
    const keys = [0, 0], hold = [false, false];
    let over = true;
    for (const [k, e] of ems.entries()) {
      const s = seen[k], me = ctx.me[k];
      if (e.crashed) throw new Stop(`${e.name}'s game crashed (jumped to an invalid address)`);
      const bad = e.logs.slice(me.logAt).find((l) => /Lua error|stack traceback|attempt to (index|call|perform|compare)|error in /i.test(l));
      if (e.logs.slice(me.logAt).some((l) => /the story only goes on (together|with your partner)/.test(l))) {
        me.parted = ctx.tick - (me.partedAt ?? -999) < 300 ? me.parted + 1 : 1;
        me.partedAt = ctx.tick;
      }
      me.logAt = e.logs.length;
      if (bad) throw new Stop(`${e.name}: script error: ${bad}`);
      // a partner who goes on from the save after its credits takes the other's game back to that save too: loading for a moment
      // (Radical Red's title screen still shows the position of before: told by the screen. What it was doing with keys, a purchase
      // of the League lost, ended there: carried on after the load it bought nothing and stopped the run)
      if (!s.p || (ctx.me[1 - k].titled && !me.titled && !s.ow && (await cb2(e)) === titleCb2)) {
        if (!ctx.me[1 - k].titled || used - (me.gone ??= used) > 60 * 60) throw new Stop(`${e.name} has no game any more`);
        over = false; me.changed = used; me.macro = null;
        // it follows the partner's CONTINUE by itself; if not, a person would press A
        if (used - me.gone > 900 && ctx.tick % 8 === 0) keys[k] = KEY.A;
        continue;
      }
      if (me.gone) {
        console.log(`  [${leg.id}] ${e.name}: back from the save of its partner's credits, at ${posStr(s.p)}`);
        Object.assign(me, { gone: null, step: 0, healed: false, bought: false, picked: false, path: null, noPath: 0, avoid: new Map(), foe: null, fought: null });
      }
      // CONTINUE after the credits plays "Previously on your quest" first: its rooms and players are the recap's, not the game's
      if (me.titled && await replaying(e)) { over = false; me.changed = used; continue; }
      await faint(leg, k, e, s, me);

      me.pos = s;
      if (me.macro) { // in the menus, one press a tick
        // (the partner back from its credits stops this game, whatever it was doing, until it loads: see `gone`)
        let n;
        try { n = await me.macro.next(); } catch (err) { if (!ctx.me[1 - k].titled || me.titled) throw err; n = { done: true }; }
        if (n.done) { me.macro = null; me.stale = true; } // the moves are read again, or the teaching starts over
        else keys[k] = n.value;
        me.changed = used; over = false;
        continue;
      }
      const battle = !s.ow;
      // (a branch of walk-branches presses its own keys here: a menu held open, a list closed with B)
      const own = leg.keys ? await leg.keys(ctx, k, e, s) : null;
      if (own !== null) { keys[k] = own; over &&= leg.done(ctx, k, s) && s.free; me.changed = used; continue; }
      if (RR && !HELP && battle && ctx.tick % 2 === 0 && (me.macro = await switchMacro(e, me, k, ctx))) {
        me.changed = used; over = false;
        continue;
      }
      // (none taken out while training: the nurse is there for that)
      // none where the leg ends: a bag left open on that tile holds back the script that starts there (the Hall of Fame's)
      // (nor while the partner is talking to a boss: the game waits 10 s for whoever is in the bag and then the battle is for one)
      const mine = s.free && ctx.tick % 8 === 0 && !(k === 1 && talking(ctx.me[0]) && !ctx.me[0].wasBattle);
      const feed = leg.list?.[me.step];
      if (mine && !battle && feed?.candies && !feed.until(s, k, ctx) && (me.macro = await candyMacro(e, me, k, ctx, feed))) { me.changed = used; over = false; continue; }
      me.mend = leg.list?.[me.step]?.mend;
      if (leg.items && !leg.ends?.(ctx, s) && (battle ? ctx.tick % 2 === 0 : mine && !leg.list?.[me.step]?.fights) && (me.macro = await itemMacro(e, me, k, battle, leg.healAt, leg.alternate))) {
        me.changed = used; over = false;
        continue;
      }
      if (mine && !battle && leg.list?.[me.step]?.mend) me.mended = true; // (a step of `mended`: all six looked after)
      if (mine && !battle) me.fit = ctx.tick; // looked at its party and wants nothing from the bag (`boss` waits for it)
      if (leg.team && !battle) {
        me.temp = [await varGet(e, 0), await varGet(e, 1)]; // the script's scratch vars (which bins hold the switches)
        if (ctx.tick % 4 === 0 || !me.known || me.stale) { me.stale = false; me.party = await partyMoves(e, RR); me.known = new Set(me.party.flat()); }
      }
      const startOver = (why, lost = true) => {
        if (lost && ++me.losses >= leg.restart) throw new Stop(`${e.name}: lost ${me.losses} times in a leg that starts over after a loss`);
        if (lost) ctx.lostAt = used;
        console.log(`  [${leg.id}] ${e.name} ${why} and is at ${posStr(s.p)}: the leg starts again (${lost ? `loss ${me.losses}` : 'back for the partner'})`);
        Object.assign(me, { step: 0, fed: null, nursed: null, healed: false, bought: RR ? me.bought : false, picked: false, path: null, noPath: 0, avoid: new Map(), foe: null, itemFails: 0, noRevive: false, gotIn: false });
      };
      // a lost battle leaves the player on another map (the whiteout); after the leg's number of them the win is set by memory
      if (battle) { if (!me.wasBattle) me.foe = null; me.fought ||= s.map; }
      else if (s.free && me.fought) {
        // a lost League run: the game takes both back to the Center and clears the four, so the leg starts again from there
        // (the Champion's win changes the map too, to the Hall of Fame: only the game's own "lost" counts)
        // (Radical Red: a battle won by the pair with one's whole team down also ends for that one in a Center: the leg starts again too)
        if (leg.restart && s.map !== me.fought && ((await e.r8(sym('gBattleOutcome'))) === 2 || (RR && world.maps.get(s.map)?.name?.includes('PokemonCenter')))) {
          startOver(`lost on ${me.fought}`);
          me.fought = null;
          // `leg.regroup`: as people would, the other comes out too and the two go back in together
          if (leg.regroup) {
            ctx.out = [true, true];
            for (const m of ctx.me) Object.assign(m, { step: 0, fed: null, nursed: null, healed: false, bought: false, picked: false, path: null, noPath: 0, avoid: new Map() });
          }
        }
        // a story battle whose script alone gives the win (leg.won): lost once, fought for real, then given to both games
        const won = s.map !== me.fought ? leg.won?.find((w) => w.trainers.includes(me.foe)) : null;
        if (won) {
          // `own`: a leader who fights each player alone is given only to the one who lost
          for (const g of won.own ? [e] : ems) {
            for (const id of won.set) await setFlag(g, id);
            for (const id of won.clear) await clearFlag(g, id);
            for (const [idx, v] of won.vars) await setVar(g, idx, v);
          }
          console.log(`  [${leg.id}] SET BY MEMORY: ${won.what}, lost by ${e.name}: ${[`flags ${won.set.join(' ')} set`, ...(won.clear.length ? [`flags ${won.clear.join(' ')} cleared`] : []), ...won.vars.map(([i, v]) => `var 0x${(0x4000 + i).toString(16)} = ${v}`)].join(', ')}`);
          for (const m of won.own ? [me] : ctx.me) m.foe = null;
        } else if (leg.spotters && s.map !== me.fought && me.foe !== null) {
          // a trainer met on the road who beat the lone starters: marked beaten in both games, as a win would
          const ids = ctx.me.map((m) => m.foe).filter((id) => id !== null);
          for (const g of ems) for (const id of ids) await setFlag(g, 0x500 + id);
          console.log(`  [${leg.id}] SET BY MEMORY: trainers ${ids.join(' ')} marked beaten, lost by ${e.name}`);
          for (const m of ctx.me) m.foe = null;
        } else if (leg.concedes && s.map !== me.fought && ++me.losses >= leg.concedes) {
          const c = concede(s, BADGE);
          if (c) {
            for (const g of ems) for (const id of c.flags(GYM_OPEN)) await setFlag(g, id);
            console.log(`  [${leg.id}] SET BY MEMORY: ${c.what}, lost ${me.losses} times by ${e.name}`);
          }
          for (const m of ctx.me) m.losses = 0;
        } else if (leg.concedes && s.map !== me.fought) console.log(`  [${leg.id}] ${e.name} lost the battle (${me.losses})`);
        me.fought = null;
      }
      // `undone`: a place where the game takes back what this leg's steps have done; both start it again
      if (s.free && leg.undone?.(ctx, k, s, leg.list)) {
        console.log(`  [${leg.id}] ${e.name} is at ${posStr(s.p)}: the game has undone the leg's steps, both start them again`);
        for (const m of ctx.me) Object.assign(m, { step: 0, path: null, noPath: 0, avoid: new Map() });
      }
      // `inside`: rooms with no way back. Out of them again with the battle won: one of the two was beaten and woke outside, and
      // the mod brought the other one out to them
      if (leg.inside && s.free && !battle) {
        if (leg.inside(ctx, s)) me.gotIn = true;
        else if (me.gotIn && me.crowned && !me.titled) {
          // a moment on the Plateau is the credits' own scene about to start; longer, the winner was left without them
          if (used - (me.uncredited ??= used) > 60 * 60) throw new Stop(`${e.name}: was in the Hall of Fame and stands free at ${posStr(s.p)} with no credits`);
        } else if (me.gotIn) startOver(me.crowned ? 'has seen its credits' : 'is out of the rooms', !me.crowned);
      }
      // won, with the partner beaten: this player's ending plays to the title and CONTINUE, and then it goes back for the other
      if (leg.ends?.(ctx, s)) me.crowned = true;
      if (me.crowned && !me.titled && !s.ow && (await cb2(e)) === titleCb2) {
        me.titled = true;
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: credits seen, at the title`);
      }
      if (battle && !me.wasBattle) me.battles++;
      // how a trainer battle ended, as the game itself records it (1 won, 2 lost)
      if (!battle && me.wasBattle && me.foe !== null) {
        const outcome = await e.r8(sym('gBattleOutcome'));
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: battle with trainer ${me.foe} over, outcome ${outcome}`);
        // a loss is lived and the battle fought again: the leg's time counts from the last one, so a hard battle won at the fifth try
        // is no standstill (the two lose together: once for both). After LIVED of them the time runs on
        if (outcome === 2 && used - ctx.lostAt > 60 * 60 && ctx.lived < LIVED) { ctx.lived++; ctx.lostAt = used; }
      }
      // (the longer of the two lists: the one who waits for the partner still has the last foe's party in memory)
      // a battle lost together teaches the leader's six: the next try's threes are chosen against them (`lessons`)
      if (!battle && me.wasBattle && me.foe !== null && me.six && !HELP && (await e.r8(sym('gBattleOutcome'))) === 2) (ctx.lessons ??= new Map()).set(me.foe, { six: ctx.me.filter((m) => m.foe === me.foe && m.six).map((m) => m.six).reduce((x, y) => (y.length > x.length ? y : x)), psychic: ctx.me.some((m) => m.psychic), hail: ctx.me.some((m) => m.hail), lost: lost(ctx, me) });
      // every trainer battle is printed with what it was and pictured, to tell which of them the two fought together
      if (battle && BATTLE_TYPE !== null && ++me.inBattle === 40) {
        const type = await e.r32(BATTLE_TYPE);
        if (type & BATTLE_TRAINER) {
          me.evolved = false;
          me.foe = OPPONENT !== null ? await e.r16(OPPONENT) : null;
          const shot = join(OUT, `battle-${leg.id}-${s.map ?? me.fought}-${e.name}-${me.battles}.png`);
          await e.shot(shot).catch(() => {});
          console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: trainer battle on ${me.fought}, type 0x${type.toString(16)}${OPPONENT !== null ? `, trainer ${me.foe}` : ''}, partner ${ctx.me[1 - k].wasBattle ? 'in a battle too' : 'not in one'}`);
          // what stood against what, species and levels (the hack keeps its parties in the clear)
          if (RR) {
            me.six = []; me.psychic = !!me.field?.psychic; me.hail = !!me.field?.hail;
            for (let slot = 0; slot < 6; slot++) { const f = await inParty(e, sym('gEnemyParty'), slot); if (f) me.six.push({ ...f, hp: f.maxHp }); }
            // (what the plan on paper reckons with, to set against what the battle then shows)
            if (process.env.WALK_BATTLE_LOG && me.six.length === 6) for (const f of me.six) console.log(`    foe ${f.species} L${f.level} hp ${f.maxHp} atk ${f.atk} def ${f.def} spa ${f.spa} spd ${f.spd} spe ${f.spe} ability ${f.ability} item ${f.item} moves ${f.moves}`);
          }
          if (RR) console.log(`  [${leg.id}] ${e.name}: foes ${await roster(e, sym('gEnemyParty'))} against ${await roster(e, PLAYER_PARTY)}`);
        }
      }
      if (battle && process.env.WALK_BATTLE_LOG === '2') await transcript(e, me, used);
      if (!battle) { me.inBattle = 0; me.softened = 0; me.softer = null; me.medicine = false; me.moves?.reset(); me.aim = null; }
      me.tell = leg.tell;
      me.wasBattle = battle;
      if (me.healWanted && s.ow && !s.free && nurseSpots(world, at, s.map).some((t) => t.map === s.map && t.x === s.x && t.y === s.y)) me.nursed = true;
      const done = leg.done(ctx, k, s);
      over &&= done && s.free;

      if (!s.free) {
        const step = leg.list?.[me.step], menu = s.ow && step?.pick !== undefined ? await menuKey(e, step.pick) : null;
        if (menu !== null) {
          keys[k] = ctx.tick % 2 ? menu : 0;
          if (keys[k] === KEY.A) me.picked = true;
        } else if (s.ow && (await yesno(e))) {
          // a shared scene asks both at once and wants the same answer from both
          // a step that says No means it: a player low on PP (healWanted) still answers the step's own question with No
          const yes = !step?.no && (leg.team || ctx.me.some((m) => m.healWanted) || leg.yes === 'always' || (leg.yes === 'ball' && (await confirming(e)) !== 'nil'));
          if (step?.no && ctx.me.some((m) => m.healWanted) && !me.saidNo) { me.saidNo = true; console.log(`  [${leg.id}] ${e.name}: low on PP, but the step's question is answered No`); }
          keys[k] = ctx.tick % 2 ? ((leg.answer?.(ctx, k) ?? yes) ? KEY.A : KEY.B) : 0;
        } else if (s.ow && !battle && me.known?.has(MOVE.cut) && ctx.tick - (me.atSpot ?? -99) < 10 && ctx.tick - (ctx.me[1 - k].calls?.tick ?? -99) < 10) {
          // "Waiting for" a partner who is held behind a tree and calls: nobody would come, so B is held, which gives the wait up
          if (!me.gaveUp) console.log(`  [${leg.id}] ${e.name} at ${posStr(s.p)} stops waiting: the partner is held behind a tree`);
          me.gaveUp = true;
          keys[k] = ctx.tick % 6 ? KEY.B : 0; hold[k] = true; // let go now and then: a text box wants a new press
        } else {
          me.catching = step?.catch ?? null;
          keys[k] = (battle && leg.battle ? await leg.battle(ctx, k, e) : null) ??
            await battleKey(ctx, e, battle, typeof leg.prefer === 'function' ? leg.prefer(k) : leg.prefer, me, leg.flee && !step?.fights);
        }
        // held by the thing it asked, which waits for the partner: still standing at it
        if (s.ow && !battle && ctx.tick - (me.atSpot ?? -99) < 10 && ctx.me[1 - k].pos?.map !== s.map) me.atSpot = ctx.tick;
        if (step?.heal && s.ow && me.atNurse) me.healed = true;
        me.path = null;
      } else {
        me.gaveUp = false;
        ctx.list = leg.list;
        const shutNow = leg.list?.[me.step]?.avoid;
        me.shut = shutNow ? new Set([...shut, ...shutNow.map((n) => at.by(n).key)]) : shut;
        me.over = done;
        // the other, who gives way, stands where there is no room to (a warp pad in a corner) and this player waits to go in there:
        // whoever has the room goes back some tiles and lets them out
        const cornered = ctx.me[1 - k].gave, there = ctx.me[1 - k].pos;
        if (leg.team && me.jam > 16 && cornered?.n >= 4 && there && cornered.here === `${there.map},${there.x},${there.y}` && there.map === s.map && Math.abs(there.x - s.x) + Math.abs(there.y - s.y) === 1) {
          me.room = { until: ctx.tick + 40, map: there.map, x: there.x, y: there.y };
          me.jam = 0; ctx.me[1 - k].gave = null;
          console.log(`  [${leg.id}] ${e.name} at ${posStr(s.p)} goes back to let the partner out`);
        }
        const makeRoom = me.room?.until > ctx.tick && me.room.map === s.map ? me.room : null;
        const want = lag?.k === k && used < lag.frames ? null : (makeRoom && { walk: (t) => t.map === s.map && Math.abs(t.x - makeRoom.x) + Math.abs(t.y - makeRoom.y) >= 4, id: 'back, the partner has no room' }) ?? regrown(ctx, k, s) ?? called(ctx, k, s) ??
          (done ? aside(ctx, k, s) ?? makeWay(ctx, k, s) : leg.want(ctx, k, s) ?? makeWay(ctx, k, s)) ?? toTree(ctx, k, s);
        const now = done ? null : leg.list?.[me.step];
        if (HELP && now?.force && !s.has(now.force)) { // a flag nothing in the game can set any more: a listed hole
          for (const g of ems) await setFlag(g, now.force);
          console.log(`  [${leg.id}] SHORTCUT: flag 0x${now.force.toString(16)} set by memory in both games (no key opens this way)`);
        }
        if (now?.teach && me.known) {
          if (++me.tries > 3) throw new Stop(`${e.name}: move ${now.teach.move} not taught by keys after three tries`);
          const slot = now.teach.species ? (s.party ?? []).findIndex((m) => m.species === now.teach.species) : now.teach.slot;
          if (slot < 0) throw new Stop(`${e.name}: no Pokemon of species ${now.teach.species} to teach move ${now.teach.move} to`);
          console.log(`  [${leg.id}] ${e.name} teaches move ${now.teach.move} from the bag`);
          // (`over`, the move to give up: all the others are kept)
          me.macro = teach(e, RR, { ...now.teach, slot }, now.teach.over ? me.party[slot].filter((m) => m !== now.teach.over) : ATTACKS);
        }
        if (now?.head && me.known) {
          if (++me.tries > 3) throw new Stop(`${e.name}: the second Pokemon not put at the head of the party by keys after three tries`);
          console.log(`  [${leg.id}] ${e.name} puts its second Pokemon at the head of the party`);
          me.macro = toHead(e, 1);
        }
        if (leg.team && s.ow) {
          const maps = new Map(world.maps);
          // a map left a moment ago is kept as it was seen (Silph's shut doors): planned from the ROM's, the way led back over the
          // stairs just taken, and from the other floor back again, for ever
          me.seen ??= new Map();
          if (world.maps.has(s.map)) me.seen.set(s.map, { map: await liveMap(e, world.maps.get(s.map)), tick: ctx.tick });
          for (const [key, v] of me.seen) if (ctx.tick - v.tick < SEEN) maps.set(key, v.map); else me.seen.delete(key);
          // a step may say what other maps will look like when the way gets there ([map, x, y, w, h, wall])
          for (const [name, x0, y0, w, h, wall] of now?.grid ?? []) {
            const key = ctx.at.by(name).key, was = maps.get(key), m = { ...was, col: was.col.slice() };
            for (let y = y0; y < y0 + h; y++) for (let x = x0; x < x0 + w; x++) m.col[y * m.w + x] = wall;
            maps.set(key, m);
          }
          if (me.seen.has(s.map)) maps.set(s.map, me.seen.get(s.map).map);
          // tiles a leg keeps off, on the map the player is on too ([map, x, y]: a story trigger that turns the player back)
          for (const [name, x, y] of leg.walls ?? []) {
            const key = ctx.at.by(name).key, was = maps.get(key), col = was.col.slice();
            col[y * was.w + x] = 1;
            maps.set(key, { ...was, col });
          }
          me.world = { rules: world.rules, maps };
        }
        let r = null;
        if (want) {
          r = await steer(ctx, k, e, s, want, leg.fight);
          keys[k] = r.key;
          // a partner drawn aside, in a doorway say, lets through only a direction kept down past the first bump: a person
          // keeps it down when the way does not open, and so does the walk
          hold[k] = !!r.hold || (me.still >= 2 && [KEY.UP, KEY.DOWN, KEY.LEFT, KEY.RIGHT].includes(r.key));
          me.atNurse = want.id === 'nurse' && !!r.arrived;
          me.waiting = !!r.waits;
          // one that moves and gets nowhere (to and fro before a door) never stands still: a few of its presses are printed
          if (me.box?.map !== s.map || Math.abs(me.box.x - s.x) > 2 || Math.abs(me.box.y - s.y) > 2) me.box = { map: s.map, x: s.x, y: s.y, since: used, shown: 0 };
          else if (!want.grind && !r.waits && !r.arrived && used - me.box.since > 3600 && me.box.shown < 24) {
            me.box.shown++;
            console.log(`  TRACE ${e.name} (${s.x},${s.y}) facing ${(await objects(e)).facing} to ${want.id} key ${keys[k]} hold ${hold[k]} path ${me.path?.length}`);
          }
          // (the macro speaks to the clerk itself: an A pressed here first opens a list it knows nothing about)
          if (now?.shop && want.id === 'clerk' && r.arrived) { keys[k] = 0; me.macro = buy(e, world.maps.get(s.map), now.shop, () => { me.bought = true; }); }
          // any other counter or machine played by menus (`menus`: { id, play }): the clerk who buys, the PC's boxes, a held item given
          if (now?.menus && want.id === now.menus.id && r.arrived && !me.bought) { keys[k] = 0; me.macro = now.menus.play(e, () => { me.bought = true; }); }
          if (me.noPath > 600) throw new Stop(`${e.name}: no way to ${want.id ?? 'the grass'} from ${posStr(s.p)}`);
          // a player's own small delays, so no two seeds press on the same frames
          if (random() < 0.03) keys[k] = 0;
        }
        // a player standing still in the only way of one who has been held up steps aside
        const here = `${s.map},${s.x},${s.y}`;
        me.jam = want && !r.arrived && me.jamAt === here ? me.jam + 1 : 0;
        me.jamAt = here;
        const mate = ctx.me[1 - k];
        // (and one who gave way twice from the same tile and found the other still in it: resting on a shop's way out, say)
        const shutIn = mate.gave?.n >= 2 && mate.gave.here === `${mate.pos?.map},${mate.pos?.x},${mate.pos?.y}`;
        // (one through with its leg too: it may have stopped before the only door the other still has to take)
        if ((leg.team || shutIn || done) && (!want || ((r.arrived || r.waits) && !r.key)) && (shutIn || mate.jam > 16) && mate.pos?.map === s.map && Math.abs(mate.pos.x - s.x) + Math.abs(mate.pos.y - s.y) === 1) {
          // never off the map's edge: a map entered again is loaded anew in this game alone (a cut tree stands once more).
          // Nor up to a tree this player cannot cut: in a passage one tile wide it would keep the cutter out for good
          const m = world.maps.get(s.map), trees = me.known?.has(MOVE.cut) ? [] : m.objects.filter((o) => o.gfx === CUT_TREE);
          const ways = [['UP', 0, -1], ['DOWN', 0, 1], ['LEFT', -1, 0], ['RIGHT', 1, 0]]
            .filter(([, x, y]) => s.x + x >= 0 && s.y + y >= 0 && s.x + x < m.w && s.y + y < m.h &&
              !trees.some((o) => Math.abs(o.x - s.x - x) + Math.abs(o.y - s.y - y) <= 1));
          if (mate.jam % 24 === 17 || (shutIn && ctx.tick % 4 === 0) || !me.aside) me.aside = ways[Math.floor(random() * ways.length)]?.[0] ?? null;
          keys[k] = (shutIn || mate.jam % 24 >= 17) && me.aside ? KEY[me.aside] : 0;
        }
      }

      if (!s.free || me.stood !== `${s.map},${s.x},${s.y}`) { me.stood = `${s.map},${s.x},${s.y}`; me.since = used; }
      else if (used - me.since >= STANDSTILL) {
        const want = leg.want(ctx, k, s);
        if (want && !done && !me.waiting && ctx.stands < 12) await standstill(ctx, leg, k, e, s, want, me);
        me.since = used;
      }

      // controls locked (or a battle stuck) with nothing on the screen changing
      const sig = s.free ? null : await signature(e, s);
      if (s.free || sig !== me.sig) {
        if (me.wait) { me.wait.secs = Math.round((used - me.changed) / 60); me.wait = null; }
        me.sig = sig; me.changed = used;
      }
      const locked = used - me.changed;
      // (a partner still in a battle of its own, or just out of one lost, is what a story scene waits for)
      const partner = ctx.me[1 - k];
      if (battle) me.foughtAt = used;
      const partnerBusy = used - partner.changed < 300 || !seen[1 - k].ow || used - (partner.foughtAt ?? -9999) < 1800;
      // a shared battle about to be given up by the mod (10 s waiting for the other game): both games kept as they stand, once a
      // battle, before anything else moves
      if (RR && battle && me.foe !== null && locked >= 420 && me.frozen !== me.battles && (ctx.frozen = (ctx.frozen ?? 0) + 1) <= 12) {
        for (const m of ctx.me) m.frozen = m.battles;
        for (const g of ems) await g.save(join(OUT, `frozen-${ctx.frozen}-${leg.id}-${g.name}.ss0`)).catch(() => {});
        console.log(`  FROZEN? [${leg.id} ${Math.round(used / 60)} s] ${e.name}: nothing changed for ${Math.round(locked / 60)} s against trainer ${me.foe}: both games kept as frozen-${ctx.frozen}`);
      }
      // a long wait with nothing changing: kept with a picture, to judge whether the screen explains it
      if (locked >= WAIT && !me.wait) {
        const shot = join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-${e.name}.png`);
        await e.shot(shot).catch(() => {});
        ctx.waits.push(me.wait = { secs: WAIT / 60, who: e.name, leg: leg.id, at: posStr(s.p), battle: !s.ow, shot, text: decode(await e.rr(STRVAR4, 120)) });
      }
      if (me.wait) me.wait.secs = Math.round(locked / 60);
      if (locked > LOCK_LIMIT && (used - me.noted > LOCK_LIMIT || used < me.noted)) {
        me.noted = used;
        console.log(`  NOTE: ${e.name} locked over ${LOCK_LIMIT / 60} s at ${posStr(s.p)} while the partner goes on; last text: "${decode(await e.rr(STRVAR4, 200))}"`);
      }
      // a shared choice (a fossil, a starter) holds one player until the other, who may be a whole cave away, makes theirs
      if (locked > (partnerBusy ? LOCK_LIMIT * 30 : LOCK_LIMIT)) {
        const text = decode(await e.rr(STRVAR4, 200));
        throw new Stop(`${e.name} locked for ${Math.round(locked / 60)} s at ${posStr(s.p)}${s.ow ? '' : ' (not in the field)'}; last text: "${text}"`);
      }
    }
    if (ctx.tick % 30 === 0) {
      trail.push(seen.map((s, k) => `${ems[k].name} ${posStr(s.p)} ${s.free ? 'free' : s.ow ? 'locked' : 'battle'} hp ${s.lead?.hp ?? '-'} step ${ctx.me[k].step ?? '-'} to ${ctx.me[k].pathId ?? '-'}`).join(' | '));
      if (ctx.tick % 450 === 0) {
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${trail.at(-1)}`);
        for (const e of ems) await e.shot(join(OUT, `now-${e.name}.png`)).catch(() => {});
      }
    }
    settled = over ? settled + 1 : 0;
    if (settled >= 8) return used;
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(TICK);
    await d.A.keys(hold[0] ? keys[0] : 0); await d.B.keys(hold[1] ? keys[1] : 0); await d.step(TICK);
    badLine(d, TICK * 2, (x) => console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${x}`));
  }
  throw new Stop(`not over after ${Math.round(leg.frames / 3600)} minutes of game time`);
}

// The lead by memory at `leg.boost`, with strong stats and the experience of that level (Medium Slow, the starters' rate; the
// party struct is pret's and CFRU stores it in the clear, so only the checksum follows the change)
async function raise(e, leg) {
  const n = leg.boost, exp = Math.floor(6 * n ** 3 / 5) - 15 * n ** 2 + 100 * n - 140;
  const mon = Buffer.from(await e.rr(PLAYER_PARTY, 100));
  mon.writeUInt32LE(exp, 36);
  let sum = 0;
  for (let i = 32; i < 80; i += 2) sum = (sum + mon.readUInt16LE(i)) & 0xffff;
  mon.writeUInt16LE(sum, 28);
  // HP under the real maximum of any starter at this level: the game recalculates the stats at its first battle
  mon[84] = n; mon.writeUInt16LE(60, 86); mon.writeUInt16LE(60, 88);
  for (let i = 0; i < 5; i++) mon.writeUInt16LE(90, 90 + i * 2);
  for (let i = 0; i < 100; i += 4) await e.w32(PLAYER_PARTY + i, mon.readUInt32LE(i));
  console.log(`  [${leg.id}] SET BY MEMORY: ${e.name}'s lead at level ${n}`);
}

// New game from power-on, the two paired from the start: the intro runs in lock-step, A on everything (both names full)
// Where a game is in the intro, as the mod itself sees it
const intro = (e) => e.lua(INTRO_LUA);

async function newGame(ctx) {
  const { d } = ctx;
  const trail = ctx.trail = [];
  let last = '';
  for (let used = 0, n = 0; used < 60 * 60 * 10; used += 30, n++) {
    if (n % 20 === 0 || used < 900) {
      const now = `A ${await intro(d.A)} | B ${await intro(d.B)}`;
      if (now !== last) trail.push(`${used}: ${now}`);
      last = now;
    }
    let both = true;
    const key = new Map();
    for (const e of [d.A, d.B]) {
      const s = await look(e), room = s.map === `${PLACE.house}.1`;
      both &&= s.free && room;
      // both start facing the console: A would open its text again and again, B only closes it
      key.set(e, room && !RR ? KEY.B : await introKey(e, KEY.A));
    }
    if (both) return used;
    if (RR && (await modeAnswer(d))) continue;
    const late = random() < 0.2;
    await d.A.keys(key.get(d.A)); if (!late) await d.B.keys(key.get(d.B));
    await d.step(4);
    await d.A.keys(0); await d.B.keys(late ? key.get(d.B) : 0);
    await d.step(4);
    await d.B.keys(0);
    await d.step(22);
  }
  throw new Stop(`the two new games do not both reach the player's room: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
}

// Radical Red's new-game questions, answered through the hack's own menus (harness/lib/walk-rr41.mjs says what is chosen). The
// menus are a shared scene, so both players answer each one, with the same answer. True when a menu was answered here.
let asked = { text: '', frames: 0 }, answers = 0;
async function modeAnswer(d) {
  const ems = [d.A, d.B], at = [];
  for (const e of ems) {
    const p = await pos(e);
    if (!p || p.group !== PLACE.house || p.map !== 1 || !(await inOverworld(e))) return false;
    at.push(decode(await e.rr(STRVAR4, 160)));
  }
  const [text, other] = at;
  const downs = rr41.newGameDowns(text, (await rrFlag(d.A, K.RR_FLAG_EASY)) === 1);
  if (downs === null || other !== text) return false;
  // the menu opens once the question has printed
  if (asked.text !== text) asked = { text, frames: 0 };
  if ((asked.frames += 30) <= 90) { await d.step(30); return true; }
  const press = async (k) => {
    await d.A.keys(k); await d.B.keys(k); await d.step(4);
    await d.A.keys(0); await d.B.keys(0); await d.step(14);
  };
  for (let i = 0; i < downs; i++) await press(KEY.DOWN);
  await e0shot(d, ++answers);
  if (answers > 12) throw new Stop('the new-game menus do not end');
  await press(KEY.A);
  console.log(`  [new-game] both: "${text.slice(0, 50)}" answered ${downs} down`);
  asked = { text: '', frames: 0 };
  return true;
}
const e0shot = (d, n) => d.A.shot(join(OUT, `question-${n}.png`));

// The marks each player has their own of (lib/coop/continue_marks.lua `left`: what a giver keeps for each, a Mega Stone say).
// Read from Radical Red's generated table; they are no part of "the same point of the story".
const OWN_MARKS = new Set(!RR ? [] : readFileSync(new URL('../lua/data/rr41/giftmarks.lua', import.meta.url), 'utf8')
  .match(/left = \{([^}]*)\}/)[1].match(/0x[0-9A-F]+/g).map((x) => Number(x).toString(16)));
const sharedPoint = async (e) => (await sharedStory(e)).split(',').filter((k) => !OWN_MARKS.has(k)).join(',');

// Both games at the same point of the story, a sane party and money
async function check(ctx) {
  const { d } = ctx;
  let a, b, ja, jb;
  const same = await d.until(async () => {
    [a, b, ja, jb] = [await sharedPoint(d.A), await sharedPoint(d.B), await joint(d.A), await joint(d.B)];
    return a === b && ja === jb;
  }, { max: 900 });
  if (same < 0) throw new Stop(`the two games are not at the same point of the story: A against B ${diffList(a, b)}; joint save A ${ja}, B ${jb}`);
  const out = [];
  for (const e of [d.A, d.B]) {
    const s = await look(e);
    const money = Number(await e.lua(MONEY_LUA));
    if (!(money >= 0 && money <= 999999)) throw new Stop(`${e.name}: money ${money}`);
    if (!(s.count >= 0 && s.count <= 6)) throw new Stop(`${e.name}: ${s.count} Pokemon in the party`);
    const l = s.lead;
    if (s.count && !(l.species > 0 && l.species < (RR ? 1376 : 412) && l.level >= 1 && l.level <= 100 && l.hp <= l.maxHp && l.maxHp > 0)) throw new Stop(`${e.name}: lead ${JSON.stringify(l)}`);
    out.push(`${e.name} ${posStr(s.p)} party ${s.count}${l ? ` species ${l.species} L${l.level} ${l.hp}/${l.maxHp}` : ''} money ${money}${RR ? ` moves ${(await partyMoves(e, RR))[0]?.filter(Boolean) ?? '-'} mode ${await modeOf(e)}` : ''}`);
  }
  if (RR) for (const e of [d.A, d.B]) if ((await modeOf(e)) !== rr41.MODE.want) throw new Stop(`${e.name} is not in ${rr41.MODE.name} mode: flags ${await modeOf(e)}`);
  return out.join('; ');
}

// What must have been taken once by each: the items both bags hold after the item ball's leg and the fossils'
async function bags(ctx, leg) {
  let items = null;
  if (leg === 'moon') items = PLACE.fossils.items;
  // an item ball's script starts by setting the item's variable: opcode, variable, item
  if (leg === 'ball') items = [game.r16(at.moon1.objects.find((o) => o.x === 11 && o.y === 35).script + 3)];
  if (!items) return;
  const have = [];
  for (const e of [ctx.d.A, ctx.d.B]) have.push(`${e.name} ${(await Promise.all(items.map((id) => bagCount(e, id)))).join('/')}`);
  console.log(`  bags of item ${items.join('/')}: ${have.join(', ')}`);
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
// --start: the states another run saved (walk-branches plays each way in a folder of its own)
const START = arg('start', null) ? join(LOCAL, 'walk', arg('start', null)) : BASE;
const from = (leg, n) => join(START, `after-${leg}-${n}.ss0`);
const BRANCH = !process.env.WALK_BRANCH ? null : /^steps?:/.test(process.env.WALK_BRANCH)
  ? (await import('./lib/branch-steps.mjs')).stepsBranch(process.env.WALK_BRANCH)
  : (await import('./lib/branch-legs.mjs')).branch(process.env.WALK_BRANCH);
const LEGS_ALL = RR ? rr41.rr41Legs(legs()) : legs();
// after a forced loss the next leg is the walk back to each other
if (process.env.FAINT) LEGS_ALL.splice(LEGS_ALL.findIndex((l) => l.id === process.env.FAINT_LEG) + 1 || LEGS_ALL.length, 0, meet);
// FireRed's way on to the League starts from the joint save and rejoin, so a run that asks for no more stays as it was
const LEAGUE = RR ? rr41.rr41League(leagueLegs()) : leagueLegs();
const AFTER_LEAGUE = ['credits', 'home'];
// Both save at the Plateau, as people do: a player who wins alone and goes on after the credits takes the other back to the last
// save of the two, and with none since Misty's gym that was hours of the other's game
const LEAGUE_IDS = LEAGUE.flatMap((l) => (l.id === 'elite' ? ['save-league', 'elite'] : [l.id]));
// Radical Red's side legs (lib/walk-rr41-side.mjs): no line walks them, the branching walk plays them after $WALK_AFTER
const SIDE = RR ? rr41Side() : [];
const order = ['new-game', ...LEGS_ALL.map((l) => l.id), 'save', 'reunion', ...LEAGUE_IDS, ...AFTER_LEAGUE, ...SIDE.map((l) => l.id)];
oneNameEach(order);
const recapOver = (d) => passRecap((n) => d.step(n), (k) => recapOn([d.A, d.B][k]), (k) => tap(d, [d.A, d.B][k], KEY.B, 4, 0));
const GAME_CLEAR = 0x82c; // FLAG_SYS_GAME_CLEAR
// the Hall of Fame, its own save and the credits, then CONTINUE in both games: A from time to time takes each back to its title
async function credits() {
  const { d } = ctx, seen = [0, 0], shots = [0, 0], hall = at.by('PokemonLeague_HallOfFame').key;
  // one who won before the other has had its credits and gone on from CONTINUE already (the elite leg)
  for (const [k, e] of [d.A, d.B].entries()) ctx.me[k].home = !!ctx.me[k].titled && (await look(e)).map !== hall;
  const title = ctx.me.map((m) => m.home);
  let frames = 0;
  while (!(title[0] && title[1])) {
    for (const [k, e] of [d.A, d.B].entries()) {
      if (title[k]) continue;
      const now = await cb2(e);
      // what each passes through, with a picture: nothing else tells where a run that never reaches the title stands
      if (now !== seen[k]) {
        console.log(`  [credits ${Math.round(frames / 60)} s] ${e.name}: cb2 ${(seen[k] = now).toString(16)}`);
        await e.shot(join(OUT, `credits-${e.name}-${++shots[k]}.png`));
      }
      title[k] = now === titleCb2;
      if (!title[k]) await tap(d, e, KEY.A, 4, 60);
    }
    if ((frames += 64) > 60 * 60 * 30) throw new Stop('the Hall of Fame and the credits do not come back to the title screen');
  }
  for (const [k, e] of [d.A, d.B].entries()) {
    if ((k || ctx.me[k].home) && (await d.until(() => inOverworld(e), { max: 900 })) >= 0) continue;
    const f = await continueGame(d, e);
    if (f < 0) throw new Stop(`${e.name}: CONTINUE does not reach the field after the credits`);
    frames += f;
  }
  const over = await recapOver(d);
  if (over < 0) throw new Stop('the "Previously on your quest" recap does not end after the credits');
  if ((await d.until(() => synced(d), { max: 3600 })) < 0) throw new Stop('the two games do not find each other again after the credits');
  for (const e of [d.A, d.B]) if (!(await flagBits(e))(GAME_CLEAR)) throw new Stop(`${e.name}: the saved game does not say the League is won`);
  return frames + over;
}
if (!order.includes(UNTIL) || (FROM && !order.includes(FROM))) throw new Error(`the legs are ${order.join(', ')}`);

const ctx = { world, at, tick: 0, waits: [], stands: 0, me: [{ logAt: 0, battles: 0, healWanted: false }, { logAt: 0, battles: 0, healWanted: false }] };
const before = FROM ? (SIDE.some((l) => l.id === FROM) && process.env.WALK_AFTER) || order[order.indexOf(FROM) - 1] : null;
if (before && !(existsSync(from(before, 'A')) && existsSync(from(before, 'B')))) throw new Error(`no states after ${before} in ${OUT}`);
// without WALK_HELP the run is by keys alone, and so must be everything it starts from
if (!HELP && (faintTag || process.env.COOP_BENCH_UNLOCK)) throw new Error('KEYS ONLY: a forced loss or a bench unlock writes into the game: not without WALK_HELP=1');
const chain = !HELP && before ? chainOf(START, before) : [];
// a folder of its own: walks side by side in one worktree would share the saves and the Lua files of the two emulators
const dropJob = ownJob('walk');
ctx.d = await Duo.start({ apart: true, ...(before ? { stateA: from(before, 'A'), stateB: from(before, 'B') } : {}) });
let name = 'connect', failed = false;
const commit = execSync('git log -1 --format=%h', { encoding: 'utf8' }).trim();
console.log(`battle moves ${CHOOSE_MOVE !== null && MOVE_CURSOR !== null ? 'chosen by the walk' : 'the first one only (no move menu symbols)'}`);
console.log(HELP ? 'WALK_HELP=1: the team is made strong by memory' : `KEYS ONLY: every write into the games is refused${chain.length ? `; resumed on ${chain.length} legs walked by keys from the new game` : ''}`);
console.log(`walk: seed ${SEED}${process.env.COOP_NET ? ` network ${process.env.COOP_NET}` : ' 0 ms'}${before ? ` resumed after ${before} (not a continuous run)` : ''}, evidence in ${OUT}`);
try {
  await ctx.d.connect();
  // as the app sends a player's settings before a game: cheat mode confirmed and Unlimited Rare Candies on; nothing else, and before the seal
  if (CANDY) {
    for (const e of [ctx.d.A, ctx.d.B]) await e.lua('coop.client.options = { convenience = {}, cheats = { rare_candies = true, money = false, flee = false }, free_mode = false }');
    console.log('WALK_CANDY=1: the app\'s cheat "Unlimited Rare Candies" is on in both games; levels come from candies used by keys, not from training');
  }
  if (!HELP) sealGames([ctx.d.A, ctx.d.B], [GATE_LUA, FELLED_LUA, CPU_LUA, INTRO_LUA, GIRL_LUA, MONEY_LUA, sharedLua]);
  const saveBoth = async () => {
    const was = await joint(ctx.d.A);
    const r = await saveFromMenu(ctx.d, ctx.d.A);
    if (!(r.asked && r.frames >= 0 && (await joint(ctx.d.A)) === was + 1 && (await joint(ctx.d.B)) === was + 1)) {
      throw new Stop(`the joint save from A's start menu does not end: asked ${r.asked}, ${r.frames} frames, joint save A ${await joint(ctx.d.A)}, B ${await joint(ctx.d.B)}`);
    }
    return r.frames;
  };
  const all = [{ id: 'new-game', run: () => newGame(ctx) }, ...LEGS_ALL.map((l) => ({ id: l.id, run: () => playLeg(ctx, l) })),
    { id: 'save', run: saveBoth },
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
      // the recap of each game holds the flags it recorded, not the player's: the story is read once it is over in both
      const over = await recapOver(d);
      if (over < 0) throw new Stop('the "Previously on your quest" recap does not end');
      frames += over;
      if ((await d.until(() => synced(d), { max: 1800 })) < 0) throw new Stop('the two restarted games do not find each other again');
      return frames;
    } }, ...LEAGUE_IDS.map((id) => ({ id, run: id === 'save-league' ? saveBoth : () => playLeg(ctx, LEAGUE.find((l) => l.id === id)) })),
    { id: 'credits', run: credits },
    { id: 'home', run: () => playLeg(ctx, homeLeg()) }];
  // (the League's legs as this ROM walks them: Radical Red changes their steps)
  const list = BRANCH ? BRANCH.legs(all, [...LEGS_ALL, ...LEAGUE, ...SIDE], ctx, playLeg, synced) : all.slice(order.indexOf(FROM ?? 'new-game'), order.indexOf(UNTIL) + 1);
  for (const leg of list) {
    name = leg.id;
    const t0 = Date.now();
    const frames = await leg.run();
    const sum = await check(ctx);
    console.log(`LEG ${leg.id}: ok, ${Math.round(frames / 60)} s of game time, ${Math.round((Date.now() - t0) / 1000)} s real; ${sum}`);
    await bags(ctx, leg.id);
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
  console.log(`waits of ${WAIT / 60} s or more with nothing changing: ${ctx.waits.length}`);
  for (const w of worst) console.log(`  ${w.secs} s ${w.who} in ${w.leg} at ${w.at}${w.battle ? ' (battle)' : ''}: "${w.text}" ${w.shot}`);
  await ctx.d.close();
  dropJob();
}
process.exit(failed ? 1 : 0);
