#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The walked co-op playthrough of Emerald up to the Stone Badge: harness/walkthrough.mjs's method (a new game paired from
// power-on, key presses only, both games checked after every leg, the joint save and the reunion) on Emerald's story. A leg
// is a goal read from the game's own progress (vars and flags), so a lost battle only sends the players back to walk again.
//
//   node harness/walkthrough-emerald.mjs [--seed N] [--until LEG] [--from LEG] [--story ask]
//
// --story ask (or WALK_STORY=ask) sets story_follow to "ask": the asked player stands, reads the question for a time
// of their own (2 to 6 seconds, or WALK_ANSWER frames) and says Go (the portal's button), and whoever walks taps B now and then.
// A question that leaves the screen before it is answered is reported.
import { mkdirSync, writeFileSync, existsSync, copyFileSync } from 'node:fs';
import { join } from 'node:path';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const SEED = Number(arg('seed', 1)), UNTIL = arg('until', 'reunion'), FROM = arg('from', null);
const STORY = arg('story', process.env.WALK_STORY ?? null), ANSWER = process.env.WALK_ANSWER ? Number(process.env.WALK_ANSWER) : null;
if (process.env.COOP_NET) process.env.COOP_NET_SEED = String(SEED);
process.env.COOP_BENCH_DIALOGUE = 'default';

const { Duo } = await import('./lib/duo.mjs');
const { KEY, LOCAL, ownJob } = await import('./lib/emu.mjs');
const { A, pos, posStr, varGet, partyMon, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM } = await import('./lib/game.mjs');
const { K, sym, romSymOr, REC, FAMILY } = await import('./lib/addr.mjs');
const { readWorld, findPath, occupied, talkSpots, isGrass } = await import('./lib/nav.mjs');
const { faint, faintTag, meet } = await import('./lib/faint.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { MoveMemory, REQUEST, offered } = await import('./lib/walk-moves.mjs');
const { sharedStory, diffList } = await import('./lib/continue-bench.mjs');
const { yesno } = await import('./scenarios/frlg-starters-pick.mjs');
const { joint, saveFromMenu, synced } = await import('./scenarios/joint-save.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');

if (FAMILY !== 'emerald') throw new Error(`this walk is Emerald's, not ${REC.id}'s`);

const TICK = 8, LOCK_LIMIT = 30 * 60, WAIT = 20 * 60, STANDSTILL = 30 * 60;
const BASE = join(LOCAL, 'walk', `emerald-seed${SEED}${process.env.COOP_NET ? '-net' : ''}${STORY ? `-${STORY}` : ''}`);
const OUT = BASE + faintTag;
mkdirSync(OUT, { recursive: true });
const world = readWorld(loadGame(REC.id), 'emerald');
const FOLLOWERS = [0xf0, 0xf3];
let rnd = SEED * 2654435761 >>> 0;
const random = () => { rnd = (rnd + 0x6D2B79F5) >>> 0; let t = Math.imul(rnd ^ (rnd >>> 15), 1 | rnd); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const sharedOrNull = (name) => { try { return sym(name); } catch { return null; } };
const CHOOSE_MOVE = sharedOrNull('HandleInputChooseMove'), MOVE_CURSOR = sharedOrNull('gMoveSelectionCursor');
const CONTROLLERS = sym('gBattlerControllerFuncs'), BUFFER_A = sym('gBattleBufferA'), MONS = sym('gBattleMons'), STRVAR4 = sym('gStringVar4'), BATTLE_TEXT = sharedOrNull('gDisplayedStringBattle');
const thumb = (n) => { const v = romSymOr(n); return v === null ? null : (v | 1); };
const CLOCK = [thumb('CB2_StartWallClock'), thumb('CB2_WallClock')], CHOOSER = thumb('CB2_StarterChoose');
// Absorb, Mega Drain, Water Gun, Bubble against rock first; then Pound, Tackle, Scratch, Peck, Ember
const ATTACKS = [24, 341, 71, 72, 55, 145, 1, 33, 10, 64, 52, 98];
const SCRIPT_PTR = A.sGlobalScriptContext + 8;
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
  stolen: 0x8E, goods: 0x8F, returned: 0x90, sailed: 0x93, letter: 0xBD, badge2: 0x868 };

async function look(e) {
  const p = await pos(e), ow = await inOverworld(e);
  const s = { ow, p, map: p ? `${p.group}.${p.map}` : null, x: p?.x, y: p?.y, cb2: await e.r32(A.gMain + 4) };
  s.free = ow && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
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
const NURSES = ['2.2', '8.4', '11.5', '3.1'];
async function healWant(ctx, me, s) {
  if (!s.lead) return null;
  if (s.lead.hp * 2 < s.lead.maxHp) me.healWanted = true;
  if (s.lead.hp === s.lead.maxHp) me.healWanted = false;
  if (!me.healWanted || !s.f('dex')) return null;
  const spots = NURSES.flatMap((map) => {
    const m = world.maps.get(map), o = m.objects.find((t) => t.lid === 1);
    return talkSpots(world, m, o.x, o.y).filter((t) => t.y > o.y).map((t) => ({ ...t, map }));
  });
  return { id: 'nurse', spots };
}
// the grass of a map nearest the player
const grass = (map) => (s) => (s.map === map ? { id: `grass:${map}`, grind: map } : onMap(map));
// in the field: A closes the request, then down to POKéNAV; inside it: down to MATCH CALL, call, hear it out, leave
const LESSON = { field: ['A', null, 'DOWN', 'DOWN', 'DOWN', null], nav: [null, null, 'DOWN', 'DOWN', 'A', null, 'A', null, 'A', null, ...Array(14).fill('A')] };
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
  { id: 'steven', frames: 60 * 60 * 40, done: (c, k, s) => s.f('letter'), want: (c, k, s) => talk(s, '24.10', 1) },
  { id: 'brawly', frames: 60 * 60 * 30, done: (c, k, s) => s.f('badge2'), want: (c, k, s) => talk(s, '3.3', 1) },
];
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
async function steer(ctx, k, e, s, want, fight) {
  const me = ctx.me[k];
  const spot = want.spots?.find((t) => t.map === s.map && t.x === s.x && t.y === s.y);
  const { facing, live } = await objects(e);
  if (spot) {
    if (facing !== spot.dir || spot.push) return { key: KEY[spot.dir] };
    return { key: ctx.tick % 2 ? KEY.A : 0, arrived: true };
  }
  let goal = want.walk;
  if (want.spots) goal = (t) => want.spots.some((w) => w.map === t.map && w.x === t.x && w.y === t.y);
  // only on the leg's own map: the nearest grass may be next door, where the walk turns back at once
  if (want.grind) goal = (t) => t.map === want.grind && isGrass(world, world.maps.get(t.map), t.x, t.y) && !(t.map === s.map && t.x === s.x && t.y === s.y);
  if (goal(s)) return { key: 0, arrived: true };

  const here = `${s.map},${s.x},${s.y}`, id = want.grind ? 'grind' : want.id;
  me.still = here === me.here ? me.still + 1 : 0;
  me.here = here;
  let i = me.path && me.pathId === id && ctx.tick < me.replanAt ? me.path.findIndex((st) => st.from.map === s.map && st.from.x === s.x && st.from.y === s.y) : -1;
  if (me.still >= 6 && i >= 0) { // something is in the way: keep off that tile for a while
    const t = me.path[i].to;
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
    const blocked = (m, x, y) => of(m).tiles.has(`${x},${y}`) || (me.avoid.get(`${m},${x},${y}`) ?? 0) > ctx.tick;
    const cost = (t) => (!fight && of(t.map).sight.has(`${t.x},${t.y}`) ? 40 : 0) + (!want.grind && isGrass(world, world.maps.get(t.map), t.x, t.y) ? 1 : 0);
    const m = world.maps.get(s.map), elev = m.elev[s.y * m.w + s.x] ?? 0;
    const start = { map: s.map, x: s.x, y: s.y, z: elev === 15 ? 0 : elev };
    me.path = findPath(world, start, goal, { blocked, cost });
    // nothing free: the other player may be in a narrow place. Plan through them before planning through anyone else, or
    // the way goes into somebody who never moves (a beaten trainer in a corridor of Mt. Moon)
    const mate = ctx.me[1 - k].pos;
    me.path ??= findPath(world, start, goal, { blocked: (m, x, y) => blocked(m, x, y) && !(mate && m === mate.map && x === mate.x && y === mate.y), cost });
    me.path ??= findPath(world, start, goal, { cost });
    me.pathId = id;
    me.replanAt = ctx.tick + 40;
    i = 0;
  }
  if (!me.path?.length) { me.noPath++; return { key: 0, noPath: true }; }
  return { key: KEY[me.path[i].dir] };
}

async function battleKey(ctx, e, inBattle, me) {
  if (ctx.tick % 2) return 0;
  if (inBattle && BATTLE_TEXT !== null && /make +room|stop +learning/.test(decode(await e.rr(BATTLE_TEXT, 120)))) return KEY.B;
  if (inBattle && CHOOSE_MOVE !== null && MOVE_CURSOR !== null) {
    const memory = (me.moves ??= new MoveMemory());
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_MOVE & ~1)) continue;
      // what the game was asked to choose from: the guest of a shared battle keeps gBattleMons empty
      const ask = offered(await e.rr(BUFFER_A + i * 0x200 + REQUEST.head, REQUEST.bytes));
      const text = BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '';
      const moves = memory.open(ask.moves, text);
      if (moves.filter((m) => ATTACKS.includes(m.id)).reduce((n, m) => n + m.pp, 0) < 8) me.healWanted = true;
      const want = ATTACKS.map((id) => moves.find((m) => m.id === id)).find(Boolean)?.n ?? moves[0]?.n ?? 0;
      const cur = await e.r8(MOVE_CURSOR + i);
      if ((cur & 1) !== (want & 1)) return want & 1 ? KEY.RIGHT : KEY.LEFT;
      if ((cur & 2) !== (want & 2)) return want & 2 ? KEY.DOWN : KEY.UP;
      memory.press(moves.find((m) => m.n === want)?.id ?? null, text);
      return KEY.A;
    }
    memory.away(BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '');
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
  const gate = await e.lua('local c = coop.client return ("real_gate %s free %s in_room %s remote %s"):format(tostring(c.real_gate), tostring(c.free), tostring(c.in_room), c.remote and (c.remote.group .. "." .. c.remote.map .. " " .. c.remote.x .. "," .. c.remote.y) or "nil")').catch((x) => x.message);
  const m = world.maps.get(s.map), near = (o) => Math.abs(o.x - s.x) <= 4 && Math.abs(o.y - s.y) <= 4;
  console.log(`  STANDSTILL [${leg.id}] ${e.name} ${posStr(s.p)} facing ${facing}: wants ${want?.id ?? (want ? 'grass' : 'nothing')}; next ${JSON.stringify(me.path?.slice(0, 3).map((t) => `${t.dir} ${t.to.map} ${t.to.x},${t.to.y}`) ?? null)}; no path ${me.noPath}; avoided ${JSON.stringify([...me.avoid].filter(([, until]) => until > ctx.tick).map(([t]) => t))}`);
  console.log(`    ${gate}; on screen ${JSON.stringify(live.filter(near))}; warps ${JSON.stringify(m?.warps.filter(near))}; last text "${decode(await e.rr(STRVAR4, 120))}"`);
  const n = `stand-${++ctx.stands}-${leg.id}-${e.name}`;
  await e.shot(join(OUT, `${n}.png`)).catch(() => {});
  await e.save(join(OUT, `${n}.ss0`)).catch(() => {});
}
async function playLeg(ctx, leg) {
  const { d } = ctx;
  const ems = [d.A, d.B];
  let used = 0, settled = 0;
  for (const me of ctx.me) Object.assign(me, { path: null, still: 0, noPath: 0, visited: null, wait: null, losses: 0, fought: null, avoid: new Map(), changed: 0, noted: -LOCK_LIMIT * 2, sig: '', wasBattle: false, invite: '-', askedAt: null });
  const trail = ctx.trail = [];
  // one of the two stands for half a minute while the other goes ahead alone, as people do
  const lag = leg.ahead ? { k: random() < 0.5 ? 0 : 1, frames: 60 * 30 } : null;
  if (lag) console.log(`  [${leg.id}] ${ems[1 - lag.k].name} goes ahead alone`);
  for (; used < leg.frames; used += TICK * 2, ctx.tick++) {
    const seen = [await look(d.A), await look(d.B)];
    for (const k of [0, 1]) { seen[k].partnerMap = seen[1 - k].map; seen[k].partnerY = seen[1 - k].y; }
    const keys = [0, 0];
    let over = true;
    for (const [k, e] of ems.entries()) {
      const s = seen[k], me = ctx.me[k];
      if (e.crashed) throw new Stop(`${e.name}'s game crashed (jumped to an invalid address)`);
      const bad = e.logs.slice(me.logAt).find((l) => /Lua error|stack traceback|attempt to (index|call|perform|compare)|error in /i.test(l));
      me.logAt = e.logs.length;
      if (bad) throw new Stop(`${e.name}: script error: ${bad}`);
      if (!s.p) throw new Stop(`${e.name} has no game any more`);
      await faint(leg, k, e, s, me);

      me.pos = s;
      const battle = !s.ow;
      if (!battle) me.moves?.reset();
      if (battle && !me.wasBattle) { me.battles++; console.log(`  [${leg.id}] ${e.name} battle/screen at ${s.map} (${s.x},${s.y})`); }
      me.wasBattle = battle;
      const done = leg.done(ctx, k, s);
      over &&= done && s.free;
      const reading = STORY === 'ask' && await answer(ctx, leg, k, e, s, me, used);

      // the Match Call lesson outside Devon: the game opens the start menu itself and wants POKéNAV, then a call
      const lesson = leg.lesson && !s.free && s.map === '0.3' && s.y < 30 && (me.lesson = (me.lesson ?? 0) + 1) > 90;
      if (lesson) {
        // one key every 40 ticks, counted from the last change between the field and the PokéNav's own screen
        if (me.lessonOw !== s.ow) { me.lessonOw = s.ow; me.lessonAt = me.lesson; }
        const t = me.lesson - me.lessonAt, seq = s.ow ? LESSON.field : LESSON.nav, step = s.ow ? seq[Math.floor(t / 40) % seq.length] : Math.floor(t / 40) < seq.length ? seq[Math.floor(t / 40)] : 'B';
        keys[k] = step && t % 40 === 0 ? KEY[step] : 0;
        me.path = null;
        me.since = me.changed = used; // a long lesson, not a standstill
      } else if (!s.free) {
        const cb = s.cb2 | 1;
        if (CLOCK.includes(cb)) keys[k] = ctx.tick % 4 === 1 ? KEY.UP : ctx.tick % 4 === 3 ? KEY.A : 0;
        else if (cb === CHOOSER) keys[k] = ctx.tick % 12 === 1 ? (k ? KEY.RIGHT : KEY.LEFT) : ctx.tick % 12 === 4 || ctx.tick % 12 === 7 ? KEY.A : ctx.tick % 12 === 10 ? KEY.B : 0;
        else if (s.ow && (await yesno(e))) {
          const no = /nickname/i.test(decode(await e.rr(STRVAR4, 160)));
          keys[k] = ctx.tick % 2 ? (no ? KEY.B : KEY.A) : 0;
        } else keys[k] = await battleKey(ctx, e, battle, me);
        me.path = null;
      } else {
        let want = reading || done || (lag?.k === k && used < lag.frames) ? null : leg.want(ctx, k, s);
        // no detour to a nurse while the partner stands in a scene: it may be waiting for this player (Together)
        const waited = seen[1 - k].ow && !seen[1 - k].free;
        if (!reading && !done && !waited && leg.heal !== false) want = (await healWant(ctx, me, s)) ?? want;
        if (want) {
          const r = await steer(ctx, k, e, s, want, true);
          keys[k] = r.key;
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
      const partnerBusy = used - ctx.me[1 - k].changed < 300;
      // a long wait with nothing changing: kept with a picture, to judge whether the screen explains it
      if (locked >= WAIT && !me.wait) {
        const shot = join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-${e.name}.png`);
        await e.shot(shot).catch(() => {});
        const other = seen[1 - k], mod = (x) => x.lua('local c = coop.client return ("free %s gate %s remote %s"):format(tostring(c.free), tostring(c.real_gate), c.remote and (c.remote.x) and (c.remote.x .. "," .. c.remote.y) or "nil")').catch((y) => y.message);
        console.log(`  WAIT [${leg.id}] ${e.name} ${s.ow ? 'field' : 'screen'} script ${(await e.r32(SCRIPT_PTR)).toString(16)} ${await mod(e)} | partner ${posStr(other.p)} ${other.free ? 'free' : other.ow ? 'locked' : 'battle'} script ${(await ems[1 - k].r32(SCRIPT_PTR)).toString(16)} ${await mod(ems[1 - k])}`);
        await ems[1 - k].shot(join(OUT, `wait-${ctx.waits.length + 1}-${leg.id}-partner.png`)).catch(() => {});
        ctx.waits.push(me.wait = { secs: WAIT / 60, who: e.name, leg: leg.id, at: posStr(s.p), battle: !s.ow, shot, text: decode(await e.rr(STRVAR4, 120)) });
      }
      if (me.wait) me.wait.secs = Math.round(locked / 60);
      if (locked > LOCK_LIMIT && (used - me.noted > LOCK_LIMIT || used < me.noted)) {
        me.noted = used;
        console.log(`  NOTE: ${e.name} locked over ${LOCK_LIMIT / 60} s at ${posStr(s.p)} while the partner goes on; last text: "${decode(await e.rr(STRVAR4, 200))}"`);
      }
      if (locked > (partnerBusy ? LOCK_LIMIT * 6 : LOCK_LIMIT)) {
        const text = decode(await e.rr(STRVAR4, 200));
        throw new Stop(`${e.name} locked for ${Math.round(locked / 60)} s at ${posStr(s.p)}${s.ow ? '' : ' (not in the field)'}; last text: "${text}"`);
      }
    }
    if (ctx.tick % 30 === 0) {
      trail.push(seen.map((s, k) => `${ems[k].name} ${posStr(s.p)} ${s.free ? 'free' : s.ow ? 'locked' : 'battle'} L${s.lead?.level ?? '-'} hp ${s.lead?.hp ?? '-'}/${s.lead?.maxHp ?? '-'} town ${s.v('TOWN')} r101 ${s.v('R101')} lab ${s.v('LAB')}`).join(' | '));
      if (ctx.tick % 450 === 0) {
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${trail.at(-1)}`);
        for (const e of ems) await e.shot(join(OUT, `now-${e.name}.png`)).catch(() => {});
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
  }
  throw new Stop(`not over after ${Math.round(leg.frames / 3600)} minutes of game time`);
}
const intro = (e) => e.lua(`local s = coop.client.screen; local l = s.last
  local pp = {}; for k, v in pairs(s.pp) do pp[#pp + 1] = k .. "=" .. (v[0] and "r0" or "-") end
  return ("mine %s sent %s waiting %s theirs [%s] adv %s mode %s stage %s step %x page %s ready %s partner %s hold %s named %s together %s shared %s passedkeys %d"):format(tostring(s.mine and s.mine.key), tostring(s.mine and s.mine.sent), tostring(s.waiting), table.concat(pp, ","), tostring(next(s.adv)), tostring(s.mode), tostring(s.stage), s:speech_step() or 0, tostring(l and l.key), tostring(l and l.ready), tostring(s.peer), tostring(s.hold ~= nil), tostring(s.named), tostring(s.together), tostring(s.shared), (function() local n = 0; for _ in pairs(s.passed) do n = n + 1 end; return n end)())`);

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
    await d.A.keys(there[0] ? 0 : KEY.A); if (!late && !there[1]) await d.B.keys(KEY.A);
    await d.step(4);
    await d.A.keys(0); await d.B.keys(late && !there[1] ? KEY.A : 0);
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
    const money = Number(await e.lua('return tostring(coop.client.save:money())'));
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
    writeFileSync(join(dir, `${e.name}.log`), e.logs.join('\n'));
  }
  writeFileSync(join(dir, 'why.txt'), `${why}\n${await ctx.d.diag().catch((x) => x.message)}\n${(ctx.trail ?? []).join('\n')}\n`);
  writeFileSync(join(dir, 'server.log'), ctx.d.serverLog.join('\n'));
  return dir;
}
const state = (leg, n) => join(OUT, `after-${leg}-${n}.ss0`);
const from = (leg, n) => join(BASE, `after-${leg}-${n}.ss0`);
if (process.env.FAINT) LEGS.push(meet);
const order = ['new-game', ...LEGS.map((l) => l.id), 'save', 'reunion'];
if (!order.includes(UNTIL) || (FROM && !order.includes(FROM))) throw new Error(`the legs are ${order.join(', ')}`);

const ctx = { world, tick: 0, waits: [], stands: 0, asks: { seen: 0, go: 0, gone: 0 }, me: [{ logAt: 0, battles: 0, healWanted: false }, { logAt: 0, battles: 0, healWanted: false }] };
const before = FROM ? order[order.indexOf(FROM) - 1] : null;
if (before && !(existsSync(from(before, 'A')) && existsSync(from(before, 'B')))) throw new Error(`no states after ${before} in ${OUT}`);
// its own emulator folder: walks run side by side would otherwise share game.sav and eval-N.lua ("Lua returned no result")
const dropJob = ownJob('walk');
ctx.d = await Duo.start({ apart: true, ...(before ? { stateA: from(before, 'A'), stateB: from(before, 'B') } : {}) });
let name = 'connect', failed = false;
console.log(`battle moves ${CHOOSE_MOVE !== null && MOVE_CURSOR !== null ? 'chosen by the walk' : 'the first one only (no move menu symbols)'}`);
console.log(`walk: seed ${SEED}, story ${STORY ?? 'auto'}${process.env.COOP_NET ? ` network ${process.env.COOP_NET}` : ' 0 ms'}${before ? ` resumed after ${before} (not a continuous run)` : ''}, evidence in ${OUT}`);
try {
  await ctx.d.connect();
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
    } }];
  for (const leg of all.slice(order.indexOf(FROM ?? 'new-game'), order.indexOf(UNTIL) + 1)) {
    name = ctx.leg = leg.id;
    const t0 = Date.now();
    const frames = await leg.run();
    const sum = await check(ctx);
    console.log(`LEG ${leg.id}: ok, ${Math.round(frames / 60)} s of game time, ${Math.round((Date.now() - t0) / 1000)} s real; ${sum}`);
    await ctx.d.A.save(state(leg.id, 'A')); await ctx.d.B.save(state(leg.id, 'B'));
    // the flash too, so a --from run continues with the same saved game
    for (const e of [ctx.d.A, ctx.d.B]) if (existsSync(e.sav)) copyFileSync(e.sav, join(OUT, `after-${leg.id}-${e.name}.sav`));
  }
  console.log(`walk: reached ${UNTIL}`);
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
