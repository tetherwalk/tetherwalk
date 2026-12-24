#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// A continuous co-op playthrough of the start of FireRed, played by walking: a new game paired from power-on, then the legs of
// harness/lib/walk-route.mjs one after the other with key presses only (no warp, no progress written into memory), and the
// joint save at the end. After every leg both games must be at the same point of the story; a game that stays locked, frozen or
// crashed stops the walk, which leaves screenshots, logs and states of both games behind.
//
//   node harness/walkthrough.mjs [--seed N] [--until LEG] [--from LEG]
//
// --seed varies the timing of the players (and of the simulated network, with COOP_NET=80/30). --from resumes from the states
// an earlier run of the same seed saved after the leg before LEG (a development aid: such a run is not a continuous one).
import { mkdirSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const SEED = Number(arg('seed', 1)), UNTIL = arg('until', 'save'), FROM = arg('from', null);
if (process.env.COOP_NET) process.env.COOP_NET_SEED = String(SEED);
// the game as players get it: a shared text box waits for both
process.env.COOP_BENCH_DIALOGUE = 'default';

const { Duo } = await import('./lib/duo.mjs');
const { KEY, LOCAL } = await import('./lib/emu.mjs');
const { A, pos, posStr, flag, varGet, partyMon, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM } = await import('./lib/game.mjs');
const { PLACE, K, sym, REC, FAMILY } = await import('./lib/addr.mjs');
const { readWorld, findPath, occupied } = await import('./lib/nav.mjs');
const { legs, places, isGrass, BADGE_FLAG, nurseSpots } = await import('./lib/walk-route.mjs');
const { faint, faintTag, meet } = await import('./lib/faint.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { sharedStory, diffList } = await import('./lib/continue-bench.mjs');
const { yesno, confirming } = await import('./scenarios/frlg-starters-pick.mjs');
const { joint, saveFromMenu } = await import('./scenarios/joint-save.mjs');

if (FAMILY !== 'frlg') throw new Error(`the walk is FireRed's and LeafGreen's, not ${REC.id}'s`);

const TICK = 8; // frames a key is held, then released: a tile is two of them
const LOCK_LIMIT = Number(process.env.WALK_LOCK_S ?? 30) * 60; // frames a game may stay locked with nothing changing
const BASE = join(LOCAL, 'walk', `seed${SEED}${process.env.COOP_NET ? '-net' : ''}`);
const OUT = BASE + faintTag;
mkdirSync(OUT, { recursive: true });

const world = readWorld(loadGame(REC.id), 'frlg');
const at = places(world);
const BADGE = BADGE_FLAG();

let rnd = SEED * 2654435761 >>> 0;
const random = () => { rnd = (rnd + 0x6D2B79F5) >>> 0; let t = Math.imul(rnd ^ (rnd >>> 15), 1 | rnd); t ^= t + Math.imul(t ^ (t >>> 7), 61 | t); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };

const sharedOrNull = (name) => { try { return sym(name); } catch { return null; } };
const CHOOSE_MOVE = sharedOrNull('HandleInputChooseMove'), MOVE_CURSOR = sharedOrNull('gMoveSelectionCursor');
const CONTROLLERS = sym('gBattlerControllerFuncs'), MONS = sym('gBattleMons'), STRVAR4 = sym('gStringVar4'), BATTLE_TEXT = sharedOrNull('gDisplayedStringBattle');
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
    else if (q[0] & 1) live.push({ lid: q[8], map: `${q[10]}.${q[9]}`, x: q.readInt16LE(0x10) - 7, y: q.readInt16LE(0x12) - 7 });
  }
  return { facing, live };
}

async function flagBits(e) {
  const p = await e.r32(A.gSaveBlock1Ptr);
  const b = await e.rr(p + K.SB1_FLAGS, 0x120);
  return (id) => ((b[id >> 3] >> (id & 7)) & 1) === 1;
}

// The next key on the way to what `want` asks for; `arrived` when there
async function steer(ctx, k, e, s, want) {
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
    const cost = (t) => (of(t.map).sight.has(`${t.x},${t.y}`) ? 40 : 0) + (!want.grind && isGrass(world, world.maps.get(t.map), t.x, t.y) ? 1 : 0);
    const m = world.maps.get(s.map), elev = m.elev[s.y * m.w + s.x] ?? 0;
    const start = { map: s.map, x: s.x, y: s.y, z: elev === 15 ? 0 : elev };
    me.path = findPath(world, start, goal, { blocked, cost });
    // nothing free: the other player or someone walking may be in a narrow place; plan through them and wait
    me.path ??= findPath(world, start, goal, { cost });
    me.pathId = id;
    me.replanAt = ctx.tick + 40;
    i = 0;
  }
  if (!me.path?.length) { me.noPath++; return { key: 0, noPath: true }; }
  return { key: KEY[me.path[i].dir] };
}

// The battle's key: A all the way; in the move list the cursor first goes to the move wanted
async function battleKey(ctx, e, inBattle, prefer) {
  if (ctx.tick % 2) return 0;
  if (inBattle && CHOOSE_MOVE !== null && MOVE_CURSOR !== null) {
    for (let i = 0; i < 4; i++) {
      if (((await e.r32(CONTROLLERS + 4 * i)) & ~1) !== CHOOSE_MOVE) continue;
      const b = await e.rr(MONS + i * BM.bytes, BM.bytes);
      const moves = [0, 1, 2, 3].map((n) => ({ n, id: b.readUInt16LE(BM.moves + 2 * n), pp: b[BM.pp + n] })).filter((m) => m.pp > 0);
      // Vine Whip and Bubble against rock; else Tackle, Scratch
      const order = prefer ? [22, 145, 55, 33, 10] : [33, 10, 22, 145, 55];
      const want = order.map((id) => moves.find((m) => m.id === id)).find(Boolean)?.n ?? moves[0]?.n ?? 0;
      const cur = await e.r8(MOVE_CURSOR + i);
      if ((cur & 1) !== (want & 1)) return want & 1 ? KEY.RIGHT : KEY.LEFT;
      if ((cur & 2) !== (want & 2)) return want & 2 ? KEY.DOWN : KEY.UP;
      return KEY.A;
    }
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

async function playLeg(ctx, leg) {
  const { d } = ctx;
  const ems = [d.A, d.B];
  let used = 0, settled = 0;
  for (const me of ctx.me) Object.assign(me, { path: null, still: 0, noPath: 0, avoid: new Map(), changed: 0, noted: -LOCK_LIMIT * 2, sig: '', wasBattle: false });
  const trail = ctx.trail = [];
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

      const battle = !s.ow;
      if (battle && !me.wasBattle) me.battles++;
      me.wasBattle = battle;
      if (me.healWanted && s.ow && !s.free && nurseSpots(world, at, s.map).some((t) => t.map === s.map && t.x === s.x && t.y === s.y)) me.nursed = true;
      const done = leg.done(ctx, k, s);
      over &&= done && s.free;

      if (!s.free) {
        if (s.ow && (await yesno(e))) {
          const yes = ctx.me.some((m) => m.healWanted) || (leg.yes === 'ball' && (await confirming(e)) !== 'nil');
          keys[k] = ctx.tick % 2 ? (yes ? KEY.A : KEY.B) : 0;
        } else keys[k] = await battleKey(ctx, e, battle, leg.prefer);
        me.path = null;
      } else {
        const want = done ? null : leg.want(ctx, k, s);
        if (want) {
          const r = await steer(ctx, k, e, s, want);
          keys[k] = r.key;
          if (me.noPath > 600) throw new Stop(`${e.name}: no way to ${want.id ?? 'the grass'} from ${posStr(s.p)}`);
          // a player's own small delays, so no two seeds press on the same frames
          if (random() < 0.03) keys[k] = 0;
        }
      }

      // controls locked (or a battle stuck) with nothing on the screen changing
      const sig = s.free ? null : await signature(e, s);
      if (s.free || sig !== me.sig) { me.sig = sig; me.changed = used; }
      const locked = used - me.changed;
      const partnerBusy = used - ctx.me[1 - k].changed < 300;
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
      if (ctx.tick % 450 === 0) console.log(`  [${leg.id} ${Math.round(used / 60)} s] ${trail.at(-1)}`);
    }
    settled = over ? settled + 1 : 0;
    if (settled >= 8) return used;
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(TICK);
    await d.A.keys(0); await d.B.keys(0); await d.step(TICK);
  }
  throw new Stop(`not over after ${Math.round(leg.frames / 3600)} minutes of game time`);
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
    if (s.count && !(l.species > 0 && l.species < 2000 && l.level >= 1 && l.level <= 100 && l.hp <= l.maxHp && l.maxHp > 0)) throw new Stop(`${e.name}: lead ${JSON.stringify(l)}`);
    out.push(`${e.name} ${posStr(s.p)} party ${s.count}${l ? ` species ${l.species} L${l.level} ${l.hp}/${l.maxHp}` : ''} money ${money}`);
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
const LEGS_ALL = legs();
// after a forced loss the next leg is the walk back to each other
if (process.env.FAINT) LEGS_ALL.splice(LEGS_ALL.findIndex((l) => l.id === process.env.FAINT_LEG) + 1 || LEGS_ALL.length, 0, meet);
const order = ['new-game', ...LEGS_ALL.map((l) => l.id), 'save'];
if (!order.includes(UNTIL) || (FROM && !order.includes(FROM))) throw new Error(`the legs are ${order.join(', ')}`);

const ctx = { world, at, tick: 0, me: [{ logAt: 0, battles: 0, healWanted: false }, { logAt: 0, battles: 0, healWanted: false }] };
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
    } }];
  for (const leg of all.slice(order.indexOf(FROM ?? 'new-game'), order.indexOf(UNTIL) + 1)) {
    name = leg.id;
    const t0 = Date.now();
    const frames = await leg.run();
    const sum = await check(ctx);
    console.log(`LEG ${leg.id}: ok, ${Math.round(frames / 60)} s of game time, ${Math.round((Date.now() - t0) / 1000)} s real; ${sum}`);
    await ctx.d.A.save(state(leg.id, 'A')); await ctx.d.B.save(state(leg.id, 'B'));
  }
  console.log(`walk: reached ${UNTIL}`);
} catch (x) {
  failed = true;
  const why = x instanceof Stop ? x.message : x.stack ?? x.message;
  console.log(`LEG ${name}: STOPPED: ${why}`);
  console.log(`evidence: ${await evidence(ctx, name, why).catch((e) => `not written: ${e.message}`)}`);
} finally {
  await ctx.d.close();
}
process.exit(failed ? 1 : 0);
