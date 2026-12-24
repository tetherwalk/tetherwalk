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

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const SEED = Number(arg('seed', 1)), UNTIL = arg('until', 'reunion'), FROM = arg('from', null);
if (process.env.COOP_NET) process.env.COOP_NET_SEED = String(SEED);
// the game as players get it: a shared text box waits for both
process.env.COOP_BENCH_DIALOGUE = 'default';

const { Duo } = await import('./lib/duo.mjs');
const { KEY, LOCAL } = await import('./lib/emu.mjs');
const { A, bagCount, pos, posStr, flag, varGet, partyMon, inOverworld, setFlag, clearFlag, setVar, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM, BATTLERS_COUNT } = await import('./lib/game.mjs');
const { PLACE, K, sym, REC, FAMILY, dataFile } = await import('./lib/addr.mjs');
const { readWorld, findPath, occupied } = await import('./lib/nav.mjs');
const { legs, places, isGrass, BADGE_FLAG, nurseSpots, MUSEUM_GUIDE, concede, aside } = await import('./lib/walk-route.mjs');
const { MoveMemory, REQUEST, bestAttack, offered } = await import('./lib/walk-moves.mjs');
const { faint, faintTag, meet } = await import('./lib/faint.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { sharedStory, diffList, recapOn } = await import('./lib/continue-bench.mjs');
const { rrFlag } = await import('./lib/boot.mjs');
const { yesno, confirming } = await import('./scenarios/frlg-starters-pick.mjs');
const { joint, saveFromMenu, synced } = await import('./scenarios/joint-save.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');

if (FAMILY !== 'frlg') throw new Error(`the walk is FireRed's and LeafGreen's, not ${REC.id}'s`);

const TICK = 8; // frames a key is held, then released: a tile is two of them
const LOCK_LIMIT = Number(process.env.WALK_LOCK_S ?? 30) * 60; // frames a game may stay locked with nothing changing
const WAIT = 20 * 60; // frames with nothing changing that count as a wait
const STANDSTILL = 30 * 60; // frames a free game may stand on one tile before the walk says why
const BASE = join(LOCAL, 'walk', `seed${SEED}${process.env.COOP_NET ? '-net' : ''}`);
const OUT = BASE + faintTag;
mkdirSync(OUT, { recursive: true });

const game = loadGame(REC.id), world = readWorld(game, 'frlg');
const at = places(world);
const BADGE = BADGE_FLAG();
const RR = REC.id === 'rr41';
const GYM_OPEN = RR ? at.museum.objects.find((o) => o.lid === MUSEUM_GUIDE).flag : null;
// the mod's drawn partner
const PARTNER = 0xf1;
// the mod's drawn followers: they stop nobody, so no way is planned round them
const FOLLOWERS = [0xf0, 0xf3];
// what Hardcore leaves set, in both games
const HARDCORE = ['RR_FLAG_HARDCORE', 'RR_FLAG_MIN_GRINDING', 'RR_FLAG_RESTRICT_PLAYER'];
const modeOf = async (e) => (await Promise.all(HARDCORE.map((n) => rrFlag(e, K[n])))).join('');

let rnd = SEED * 2654435761 >>> 0;
const random = () => { rnd = (rnd + 0x6D2B79F5) >>> 0; let t = Math.imul(rnd ^ (rnd >>> 15), 1 | rnd); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

const sharedOrNull = (name) => { try { return sym(name); } catch { return null; } };
const CHOOSE_MOVE = sharedOrNull('HandleInputChooseMove'), MOVE_CURSOR = sharedOrNull('gMoveSelectionCursor');
const BUFFER_A = sym('gBattleBufferA');
const CONTROLLERS = sym('gBattlerControllerFuncs'), MONS = sym('gBattleMons'), STRVAR4 = sym('gStringVar4'), BATTLE_TEXT = sharedOrNull('gDisplayedStringBattle');
const CHOOSE_ACTION = sharedOrNull('HandleInputChooseAction#1'), ACTION_CURSOR = sharedOrNull('gActionSelectionCursor');
const OPPONENT = sharedOrNull('gTrainerBattleOpponent_A');
const BATTLE_TYPE = sharedOrNull('gBattleTypeFlags'), BATTLE_TRAINER = 1 << 3;
// attacks the walk knows to deal damage: Razor Leaf, Tackle, Scratch, Vine Whip, Water Gun, Bubble, Bite
const ATTACKS = [75, 33, 10, 22, 55, 145, 44, 345];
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
  return (id) => ((b[id >> 3] >> (id & 7)) & 1) === 1;
}

// The next key on the way to what `want` asks for; `arrived` when there
async function steer(ctx, k, e, s, want, fight) {
  const me = ctx.me[k];
  const spot = want.spots?.find((t) => t.map === s.map && t.x === s.x && t.y === s.y);
  const { facing, live } = await objects(e);
  if (spot) {
    if (facing !== spot.dir) return { key: KEY[spot.dir] };
    return { key: ctx.tick % 2 ? KEY.A : 0, arrived: true };
  }
  let goal = want.walk;
  if (want.spots) goal = (t) => want.spots.some((w) => w.map === t.map && w.x === t.x && w.y === t.y);
  if (want.grind) goal = (t) => isGrass(world, world.maps.get(t.map), t.x, t.y) && !(t.map === s.map && t.x === s.x && t.y === s.y);
  if (goal(s)) return { key: 0, arrived: true };

  const here = `${s.map},${s.x},${s.y}`, id = want.grind ? 'grind' : want.id;
  me.still = here === me.here ? me.still + 1 : 0;
  me.here = here;
  // the partner drawn on the next tile (the mod draws them beside a player who stands on their real tile): two tiles away
  // from here first, and they are drawn where they are again
  const nextTile = me.path?.find((st) => st.from.map === s.map && st.from.x === s.x && st.from.y === s.y)?.to;
  if (me.still >= 5 && !(me.detour > ctx.tick) && nextTile && live.some((o) => o.lid === PARTNER && o.x === nextTile.x && o.y === nextTile.y)) {
    me.detour = ctx.tick + 30; me.from = { x: s.x, y: s.y }; me.path = null; me.still = 0; me.avoid.clear();
    console.log(`  ${ctx.me.indexOf(me) ? 'B' : 'A'} at ${s.map} (${s.x},${s.y}): the partner is drawn on the next tile (${nextTile.x},${nextTile.y}) of the way, steps aside`);
  }
  if (me.detour > ctx.tick) goal = (t) => Math.abs(t.x - me.from.x) + Math.abs(t.y - me.from.y) >= 2;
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

// The slot of the attack that does most to the foes still standing, by type (a lone starter that keeps tackling, or uses Razor Leaf on
// poison types, loses to Mt. Moon's trainers); null where the hack's battle structure is not the engine's own
const TYPES = 0x21;
async function strongest(e, moves, own) {
  if (BM.pp !== 0x24 || BATTLERS_COUNT === null) return null;
  const n = await e.r8(BATTLERS_COUNT), foes = [];
  for (const i of [1, 3]) {
    if (i >= n) continue;
    const f = await e.rr(MONS + i * BM.bytes, BM.bytes);
    if (f.readUInt16LE(BM.species) && f.readUInt16LE(BM.hp)) foes.push([f[TYPES], f[TYPES + 1]]);
  }
  return bestAttack(moves, own, foes)?.n ?? null;
}

// The battle's key: A all the way; in the move list the cursor first goes to the move wanted
async function battleKey(ctx, e, inBattle, prefer, me, flee) {
  if (ctx.tick % 2) return 0;
  // a fifth move is turned down: A all the way would put a status move over the only attack and the battles would never end
  const text = inBattle && BATTLE_TEXT !== null ? decode(await e.rr(BATTLE_TEXT, 120)) : '';
  if (/make +room/.test(text)) return KEY.B;
  // out of a wild battle through RUN (action menu: 0 FIGHT, 1 BAG, 2 POKEMON, 3 RUN), as a player crossing a long cave does
  if (inBattle && flee && CHOOSE_ACTION !== null && ACTION_CURSOR !== null && BATTLE_TYPE !== null && !((await e.r32(BATTLE_TYPE)) & BATTLE_TRAINER)) {
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_ACTION & ~1)) continue;
      const cur = await e.r8(ACTION_CURSOR + i);
      return cur === 3 ? KEY.A : cur < 2 ? KEY.DOWN : KEY.RIGHT;
    }
  }
  if (inBattle && CHOOSE_MOVE !== null && MOVE_CURSOR !== null) {
    const memory = (me.moves ??= new MoveMemory());
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== (CHOOSE_MOVE & ~1)) continue;
      const ask = offered(await e.rr(BUFFER_A + i * 0x200 + REQUEST.head, REQUEST.bytes));
      const moves = memory.open(ask.moves, text);
      // few attacks left: back to a nurse before only the status moves remain
      if (moves.filter((m) => ATTACKS.includes(m.id)).reduce((n, m) => n + m.pp, 0) < 8) me.healWanted = true;
      // Vine Whip and Bubble against rock; else Tackle, Scratch
      const order = prefer ? [345, 75, 22, 145, 55, 33, 10, 44] : [33, 10, 345, 75, 22, 145, 55, 44];
      // the foes are only known where gBattleMons is kept
      const kept = (await e.r16(MONS + i * BM.bytes + BM.species)) === ask.species;
      const want = (kept ? await strongest(e, moves, ask.types) : null) ?? order.map((id) => moves.find((m) => m.id === id)).find(Boolean)?.n ?? moves[0]?.n ?? 0;
      const cur = await e.r8(MOVE_CURSOR + i);
      if ((cur & 1) !== (want & 1)) return want & 1 ? KEY.RIGHT : KEY.LEFT;
      if ((cur & 2) !== (want & 2)) return want & 2 ? KEY.DOWN : KEY.UP;
      memory.press(moves.find((m) => m.n === want)?.id ?? null, text);
      return KEY.A;
    }
    memory.away(text);
  }
  return KEY.A;
}

// What changes on a screen that is working
async function signature(e, s) {
  const parts = [s.map, s.x, s.y, s.cb2, await e.r32(SCRIPT_PTR), (await e.rr(STRVAR4, 80)).toString('hex')];
  if (!s.ow) {
    for (let i = 0; i < 4; i++) parts.push((await e.rr(MONS + i * BM.bytes + BM.hp, 2)).toString('hex'), await e.r32(CONTROLLERS + 4 * i));
    if (BATTLE_TEXT !== null) parts.push((await e.rr(BATTLE_TEXT, 60)).toString('hex'));
  }
  return parts.join();
}

class Stop extends Error {}

// A player free but standing on one tile for half a minute while the walk wants it elsewhere: what the walk, the game and
// the mod each say about it, once per tile, with a picture and a state of both games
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
  for (const me of ctx.me) Object.assign(me, { path: null, still: 0, noPath: 0, visited: null, wait: null, losses: 0, fought: null, inBattle: 0, avoid: new Map(), changed: 0, foe: null, noted: -LOCK_LIMIT * 2, sig: '', wasBattle: false });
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
  for (; used < leg.frames; used += TICK * 2, ctx.tick++) {
    const seen = [await look(d.A), await look(d.B)];
    for (const k of [0, 1]) { seen[k].partnerMap = seen[1 - k].map; seen[k].partnerY = seen[1 - k].y; }
    for (const k of [0, 1]) if (leg.held && seen[k].ow && seen[k].map === leg.held.map) await setVar(ems[k], leg.held.idx, leg.held.value);
    // cleared on the spot, not once at the start: a mark made by an earlier leg came back after the museum
    for (const k of [0, 1]) if (leader && seen[k].ow && seen[k].map === at.gym && !seen[k].badge) await clearFlag(ems[k], leader);
    if (leg.unmark) for (const k of [0, 1]) if (seen[k].ow && seen[k].map === at[leg.unmark.map] && !await flag(ems[k], leg.unmark.badge)) await clearFlag(ems[k], 0x500 + leg.unmark.trainer);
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
      // a lost battle leaves the player on another map (the whiteout); after the leg's number of them the win is set by memory
      if (battle) { if (!me.wasBattle) me.foe = null; me.fought = s.map; }
      else if (s.free && me.fought) {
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
      if (battle && !me.wasBattle) me.battles++;
      // every trainer battle is printed with what it was and pictured, to tell which of them the two fought together
      if (battle && BATTLE_TYPE !== null && ++me.inBattle === 40) {
        const type = await e.r32(BATTLE_TYPE);
        if (type & BATTLE_TRAINER) {
          me.foe = OPPONENT !== null ? await e.r16(OPPONENT) : null;
          const shot = join(OUT, `battle-${leg.id}-${s.map ?? me.fought}-${e.name}-${me.battles}.png`);
          await e.shot(shot).catch(() => {});
          console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${e.name}: trainer battle on ${me.fought}, type 0x${type.toString(16)}${OPPONENT !== null ? `, trainer ${me.foe}` : ''}, partner ${ctx.me[1 - k].wasBattle ? 'in a battle too' : 'not in one'}`);
        }
      }
      if (!battle) { me.inBattle = 0; me.moves?.reset(); }
      me.wasBattle = battle;
      if (me.healWanted && s.ow && !s.free && nurseSpots(world, at, s.map).some((t) => t.map === s.map && t.x === s.x && t.y === s.y)) me.nursed = true;
      const done = leg.done(ctx, k, s);
      over &&= done && s.free;

      if (!s.free) {
        if (s.ow && (await yesno(e))) {
          // a shared scene asks both at once and wants the same answer from both
          const yes = ctx.me.some((m) => m.healWanted) || leg.yes === 'always' || (leg.yes === 'ball' && (await confirming(e)) !== 'nil');
          keys[k] = ctx.tick % 2 ? (yes ? KEY.A : KEY.B) : 0;
        } else keys[k] = await battleKey(ctx, e, battle, typeof leg.prefer === 'function' ? leg.prefer(k) : leg.prefer, me, leg.flee);
        me.path = null;
      } else {
        const want = lag?.k === k && used < lag.frames ? null : done ? aside(ctx, k, s) : leg.want(ctx, k, s);
        if (want) {
          const r = await steer(ctx, k, e, s, want, leg.fight);
          keys[k] = r.key;
          if (me.noPath > 600) throw new Stop(`${e.name}: no way to ${want.id ?? 'the grass'} from ${posStr(s.p)}`);
          // a player's own small delays, so no two seeds press on the same frames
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
      const sig = s.free ? null : await signature(e, s);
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
      trail.push(seen.map((s, k) => `${ems[k].name} ${posStr(s.p)} ${s.free ? 'free' : s.ow ? 'locked' : 'battle'} L${s.lead?.level ?? '-'} hp ${s.lead?.hp ?? '-'}/${s.lead?.maxHp ?? '-'} lab ${s.vars.lab}`).join(' | '));
      if (ctx.tick % 450 === 0) {
        console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${trail.at(-1)}`);
        for (const e of ems) await e.shot(join(OUT, `now-${e.name}.png`)).catch(() => {});
      }
    }
    settled = over ? settled + 1 : 0;
    if (settled >= 8) return used;
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(TICK);
    await d.A.keys(0); await d.B.keys(0); await d.step(TICK);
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
const intro = (e) => e.lua(`local s = coop.client.screen; local l = s.last
  local pp = {}; for k, v in pairs(s.pp) do pp[#pp + 1] = k .. "=" .. (v[0] and "r0" or "-") end
  return ("mine %s sent %s waiting %s theirs [%s] adv %s mode %s stage %s step %x page %s ready %s partner %s hold %s named %s together %s shared %s passedkeys %d"):format(tostring(s.mine and s.mine.key), tostring(s.mine and s.mine.sent), tostring(s.waiting), table.concat(pp, ","), tostring(next(s.adv)), tostring(s.mode), tostring(s.stage), s:speech_step() or 0, tostring(l and l.key), tostring(l and l.ready), tostring(s.peer), tostring(s.hold ~= nil), tostring(s.named), tostring(s.together), tostring(s.shared), (function() local n = 0; for _ in pairs(s.passed) do n = n + 1 end; return n end)())`);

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
    for (const e of [d.A, d.B]) {
      const s = await look(e);
      both &&= s.free && s.map === `${PLACE.house}.1`;
    }
    if (both) return used;
    if (RR && (await hardcoreAnswer(d))) continue;
    const late = random() < 0.2;
    await d.A.keys(KEY.A); if (!late) await d.B.keys(KEY.A);
    await d.step(4);
    await d.A.keys(0); await d.B.keys(late ? KEY.A : 0);
    await d.step(4);
    await d.B.keys(0);
    await d.step(22);
  }
  throw new Stop(`the two new games do not both reach the player's room: A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
}

// Radical Red's new-game questions, answered through the hack's own menus: No to "simply play", Difficulty Options, Hardcore,
// Done, Done. The menus are a shared scene, so both players answer each one, with the same answer. True when a menu was
// answered here.
let asked = { text: '', frames: 0 }, answers = 0;
async function hardcoreAnswer(d) {
  const ems = [d.A, d.B], at = [];
  for (const e of ems) {
    const p = await pos(e);
    if (!p || p.group !== PLACE.house || p.map !== 1 || !(await inOverworld(e))) return false;
    at.push(decode(await e.rr(STRVAR4, 160)));
  }
  const [text, other] = at;
  const set = (await rrFlag(d.A, K.RR_FLAG_HARDCORE)) === 1;
  const downs = /simply play/.test(text) ? 1 : /to customize/.test(text) ? (set ? 3 : 0) : /difficulty option/.test(text) ? (set ? 4 : 2) : null;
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

// Both games at the same point of the story, a sane party and money
async function check(ctx) {
  const { d } = ctx;
  let a, b, ja, jb;
  const same = await d.until(async () => {
    [a, b, ja, jb] = [await sharedStory(d.A), await sharedStory(d.B), await joint(d.A), await joint(d.B)];
    return a === b && ja === jb;
  }, { max: 900 });
  if (same < 0) throw new Stop(`the two games are not at the same point of the story: A against B ${diffList(a, b)}; joint save A ${ja}, B ${jb}`);
  const out = [];
  for (const e of [d.A, d.B]) {
    const s = await look(e);
    const money = Number(await e.lua('return tostring(coop.client.save:money())'));
    if (!(money >= 0 && money <= 999999)) throw new Stop(`${e.name}: money ${money}`);
    if (!(s.count >= 0 && s.count <= 6)) throw new Stop(`${e.name}: ${s.count} Pokemon in the party`);
    const l = s.lead;
    if (s.count && !(l.species > 0 && l.species < (RR ? 1376 : 412) && l.level >= 1 && l.level <= 100 && l.hp <= l.maxHp && l.maxHp > 0)) throw new Stop(`${e.name}: lead ${JSON.stringify(l)}`);
    out.push(`${e.name} ${posStr(s.p)} party ${s.count}${l ? ` species ${l.species} L${l.level} ${l.hp}/${l.maxHp}` : ''} money ${money}${RR ? ` hardcore ${await modeOf(e)}` : ''}`);
  }
  if (RR) for (const e of [d.A, d.B]) if ((await modeOf(e)) !== '111') throw new Stop(`${e.name} is not in Hardcore: flags ${await modeOf(e)}`);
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
    writeFileSync(join(dir, `${e.name}.log`), e.logs.join('\n'));
  }
  writeFileSync(join(dir, 'why.txt'), `${why}\n${await ctx.d.diag().catch((x) => x.message)}\n${(ctx.trail ?? []).join('\n')}\n`);
  writeFileSync(join(dir, 'server.log'), ctx.d.serverLog.join('\n'));
  return dir;
}

const state = (leg, n) => join(OUT, `after-${leg}-${n}.ss0`);
const from = (leg, n) => join(BASE, `after-${leg}-${n}.ss0`);
const LEGS_ALL = legs();
// after a forced loss the next leg is the walk back to each other
if (process.env.FAINT) LEGS_ALL.splice(LEGS_ALL.findIndex((l) => l.id === process.env.FAINT_LEG) + 1 || LEGS_ALL.length, 0, meet);
const order = ['new-game', ...LEGS_ALL.map((l) => l.id), 'save', 'reunion'];
if (!order.includes(UNTIL) || (FROM && !order.includes(FROM))) throw new Error(`the legs are ${order.join(', ')}`);

const ctx = { world, at, tick: 0, waits: [], stands: 0, me: [{ logAt: 0, battles: 0, healWanted: false }, { logAt: 0, battles: 0, healWanted: false }] };
const before = FROM ? order[order.indexOf(FROM) - 1] : null;
if (before && !(existsSync(from(before, 'A')) && existsSync(from(before, 'B')))) throw new Error(`no states after ${before} in ${OUT}`);
ctx.d = await Duo.start({ apart: true, ...(before ? { stateA: from(before, 'A'), stateB: from(before, 'B') } : {}) });
let name = 'connect', failed = false;
console.log(`battle moves ${CHOOSE_MOVE !== null && MOVE_CURSOR !== null ? 'chosen by the walk' : 'the first one only (no move menu symbols)'}`);
console.log(`walk: seed ${SEED}${process.env.COOP_NET ? ` network ${process.env.COOP_NET}` : ' 0 ms'}${before ? ` resumed after ${before} (not a continuous run)` : ''}, evidence in ${OUT}`);
try {
  await ctx.d.connect();
  const all = [{ id: 'new-game', run: () => newGame(ctx) }, ...LEGS_ALL.map((l) => ({ id: l.id, run: () => playLeg(ctx, l) })),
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
      // the recap of each game holds the flags it recorded, not the player's: the story is read once it is over in both
      const over = await d.until(async () => !(await recapOn(d.A)) && !(await recapOn(d.B)), { max: 7200 });
      if (over < 0) throw new Stop('the "Previously on your quest" recap does not end');
      frames += over;
      if ((await d.until(() => synced(d), { max: 1800 })) < 0) throw new Stop('the two restarted games do not find each other again');
      return frames;
    } }];
  for (const leg of all.slice(order.indexOf(FROM ?? 'new-game'), order.indexOf(UNTIL) + 1)) {
    name = leg.id;
    const t0 = Date.now();
    const frames = await leg.run();
    const sum = await check(ctx);
    console.log(`LEG ${leg.id}: ok, ${Math.round(frames / 60)} s of game time, ${Math.round((Date.now() - t0) / 1000)} s real; ${sum}`);
    await bags(ctx, leg.id);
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
  console.log(`waits of ${WAIT / 60} s or more with nothing changing: ${ctx.waits.length}`);
  for (const w of worst) console.log(`  ${w.secs} s ${w.who} in ${w.leg} at ${w.at}${w.battle ? ' (battle)' : ''}: "${w.text}" ${w.shot}`);
  await ctx.d.close();
}
process.exit(failed ? 1 : 0);
