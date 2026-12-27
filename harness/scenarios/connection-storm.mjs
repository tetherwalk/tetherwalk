// SPDX-License-Identifier: GPL-3.0-or-later

// connection-storm: does a pair survive network cuts and crashes at random moments without losing or corrupting anything?
// Seeded: COOP_STORM_EVENTS events (default 8), each on a fresh pair. An event prepares a phase (COOP_STORM_PHASES=walk,battle,
// trainer,save), makes a joint save, changes money and bag (so what is held differs from what is saved), starts the phase's activity
// and at a seeded frame does one of:
//   cut-guest / cut-host / cut-both  the network of B / A / both is gone for 0.5-20 s (connections cut, new ones refused)
//   kill       one emulator is killed with SIGKILL, a new process takes CONTINUE on the same .sav and joins the same room
//   killsave   (save phase) the same, a few frames after the victim's .sav first changes: during the save write or the checkpoint
// What each player has a right to keep (money, party: PID, species, level, exp, item, HP; bag; joint save number):
//   - a network cut takes nothing: what the game held just before the event (after a battle: HP may drop, level, exp and money
//     may rise; who is in the party, the items held and the bag stay);
//   - after a kill, a game is one whole state that was saved: its last completed joint save (in the save phase the previous or
//     the new one), or a joint checkpoint (the mod loads the newest one both hold when a game starts again); never a mix, and the
//     two games must be at the same one. A partner that was not sent back keeps what it held.
// Also: both connected again within LIMIT frames, both free, no Lua error, no new difference in shared flags and vars, both .sav files
// readable (lib/save-image.mjs), every checkpoint the index names has its state file.
// Run by name only (heavy): COOP_STORM_SEED=1 [COOP_NET=80/30] node harness/run.mjs connection-storm
// One event again: COOP_STORM_ONLY=<i> with the same seed, events and phases.
// Two storms at the same time need a COOP_LOCAL each: the saves carry the event's name, not the run's.
import { existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { SEAT_SILENT_MS } from '../../server/server.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { Emu, KEY, LUA_MAIN, LOCAL } from '../lib/emu.mjs';
import { A, pos, inOverworld, cb2, givePokemon, giveItem, bagAll, partyMon, warpVia, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { look } from '../lib/bot.mjs';
import { story, sharedDiff, luaErrors } from '../lib/invariants.mjs';
import { msgRe } from '../lib/msg.mjs';
import { parseSave } from '../lib/save-image.mjs';
import { acquireSlots } from '../lib/benchlock.mjs';
import { teleport } from '../lib/story-case.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { saveFromMenu, joint, synced, lua } from './joint-save.mjs';
import { bothToRoute101, encounter } from './wild-pair-battle.mjs';
import { loadGame } from '../../tools/story-lib.mjs';

export const title = 'connection storm: network cuts and kill -9 at seeded random frames while walking, in battles and while saving: nothing lost, nothing corrupted';
export const unlocked = true;

const SEED = Number(process.env.COOP_STORM_SEED ?? 1), EVENTS = Number(process.env.COOP_STORM_EVENTS ?? 8);
const PHASES = (process.env.COOP_STORM_PHASES ?? 'walk,battle,trainer,save').split(',');
const ONLY = process.env.COOP_STORM_ONLY === undefined ? null : Number(process.env.COOP_STORM_ONLY);
const LIMIT = 1800; // frames (30 s) to be together again after the network is back or the new process joined
const POTION = 13;
// the last frame of each phase an event may fire at, counted from the start of the activity
const WINDOW = { walk: 600, battle: 900, trainer: 900, save: 420 };

// (the helpers exported here are trio-connection-storm's too: the games are d.all, A and B or A, B and C)
export const rng = (seed) => { let s = seed >>> 0; return () => { s = (s + 0x6D2B79F5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; };

// the whole plan comes from the seed before anything runs, so one event can be repeated alone
function plan() {
  const r = rng(SEED * 7919), kinds = ['cut-guest', 'cut-host', 'cut-both', 'kill', 'killsave'];
  const shuffled = () => kinds.map((k) => [r(), k]).sort((a, b) => a[0] - b[0]).map((x) => x[1]);
  let bag = [];
  return Array.from({ length: EVENTS }, (_, i) => {
    const phase = PHASES[(i + SEED) % PHASES.length];
    if (!bag.length) bag = shuffled();
    let kind = bag.pop();
    if (kind === 'killsave' && phase !== 'save') kind = 'kill';
    return { i, phase, kind, at: kind === 'killsave' ? Math.floor(r() * 180) : Math.floor(r() * WINDOW[phase]),
      cut: 30 + Math.floor(r() * 1171), victim: r() < 0.5 ? 'A' : 'B', saver: r() < 0.5 ? 'A' : 'B', sub: Math.floor(r() * 2 ** 31) };
  });
}

export class Killed extends Error {}
export const kill9 = async (e) => { if (e.dead) return; e.proc.kill('SIGKILL'); await e.exited; };
export const connected = async (e) => (await lua(e, 'coop.client.in_room and coop.client.partner_present')) === 'true';

export async function snap(e) {
  const party = [];
  for (let i = 0, n = await e.r8(PLAYER_PARTY_COUNT); i < n; i++) {
    const m = await partyMon(e, i);
    party.push({ id: `${m.pid.toString(16)}/${m.species}`, item: m.item, level: m.level, exp: m.exp, hp: m.hp });
  }
  return { money: Number(await lua(e, 'coop.client.save:money()')), joint: await joint(e), party,
    bag: (await bagAll(e)).map(([p, id, n]) => `${p}:${id}x${n}`).join(' ') };
}
export const show = (s) => `money ${s.money} joint ${s.joint} party [${s.party.map((m) => `${m.id} L${m.level} exp ${m.exp} hp ${m.hp} item ${m.item}`).join(', ')}] bag [${s.bag}]`;

// what differs between a game and one of the states it may be in; exact = a loaded save (joint number included), else `battle`
// allows what a battle changes
export function differs(now, want, { exact, battle }) {
  const why = [];
  if (battle ? now.money < want.money : now.money !== want.money) why.push(`money ${want.money} -> ${now.money}`);
  if (exact && now.joint !== want.joint) why.push(`joint ${want.joint} -> ${now.joint}`);
  if (now.bag !== want.bag) why.push(`bag [${want.bag}] -> [${now.bag}]`);
  if (now.party.length !== want.party.length) why.push(`party size ${want.party.length} -> ${now.party.length}`);
  else now.party.forEach((m, i) => {
    const w = want.party[i];
    for (const k of ['id', 'item']) if (m[k] !== w[k]) why.push(`mon ${i} ${k} ${w[k]} -> ${m[k]}`);
    for (const k of ['level', 'exp']) if (battle ? m[k] < w[k] : m[k] !== w[k]) why.push(`mon ${i} ${k} ${w[k]} -> ${m[k]}`);
    if (!battle && m.hp !== w.hp) why.push(`mon ${i} hp ${w.hp} -> ${m.hp}`);
  });
  return why;
}

// The state of a game at each joint checkpoint it files (the log line "checkpoint <id> (...)"), so that a later load of that
// checkpoint can be told apart from a mix. Looked at after every step.
export function watchCheckpoints(d) {
  const orig = d.step.bind(d), seen = new Map(), snaps = Object.fromEntries(d.all.map((e) => [e.name, {}]));
  const look4 = async () => {
    for (const e of d.all) {
      const w = e.name;
      if (e.dead) continue;
      const at = seen.get(e) ?? 0, lines = e.logs.slice(at);
      seen.set(e, at + lines.length);
      for (const l of lines) {
        const m = /^checkpoint (\S+) \((?:autosave|slot|before)/.exec(l);
        if (m) snaps[w][m[1]] = await snap(e);
      }
    }
  };
  d.step = async (n) => { for (let left = n; left > 0; left -= 6) { await orig(Math.min(6, left)); await look4(); } };
  return snaps;
}

export function dump(d, name, extra = {}) {
  const dir = join(LOCAL, 'storm', name);
  mkdirSync(dir, { recursive: true });
  for (const [w, e] of Object.entries({ ...Object.fromEntries(d.all.map((x) => [x.name, x])), ...extra })) writeFileSync(join(dir, `${w}.log`), e.logs.filter((x) => !x.startsWith('__EVAL__')).join('\n'));
  if (d.serverLog) writeFileSync(join(dir, 'server.log'), d.serverLog.join('\n'));
  return dir;
}

const savBytes = (e) => (existsSync(e.sav) ? readFileSync(e.sav) : Buffer.alloc(0));
export function savProblem(e) {
  const s = parseSave(savBytes(e));
  return s.ok ? null : `${e.name}'s .sav is not readable: ${s.why}`;
}
// every state the checkpoint index names must be a whole file beside it
export function cpProblems(e) {
  const out = [], walk = (dir) => {
    for (const f of readdirSync(dir, { withFileTypes: true })) {
      const p = join(dir, f.name);
      if (f.isDirectory()) walk(p);
      else if (f.name === 'index.json') {
        let index;
        try { index = JSON.parse(readFileSync(p, 'utf8')); } catch (x) { out.push(`${e.name}: checkpoint index unreadable (${x.message})`); continue; }
        const entries = [...Object.values(index.pairs ?? {}).flatMap((q) => [...Object.values(q.auto ?? {}), ...Object.values(q.slots ?? {})]), ...Object.values(index.solo ?? {})];
        for (const c of entries) {
          if (!c?.id || c.x) continue;
          const ss = join(dirname(p), `${c.id}.ss`);
          if (!existsSync(ss) || statSync(ss).size === 0) out.push(`${e.name}: checkpoint ${c.id} is in the index without its state file`);
        }
      }
    }
  };
  if (existsSync(join(e.dir, 'cp'))) walk(join(e.dir, 'cp'));
  return out;
}

// Fires the event after `at` frames of d.step (killsave: `at` frames after the watched .sav first changes), and for a cut gives the
// network back `cut` frames later. A kill makes the running step throw Killed.
// The trio passes ev.sides (the games cut), its own `together` and the kind 'half': the victim's connections go silent for `cut` frames,
// then its own socket fails and the relay is never told (a phone that changed network). The relay gives a seat back only after
// SEAT_SILENT_MS of real time, so the socket fails no sooner than that.
export function arm(d, ev, together = async () => (await connected(d.A)) && (await connected(d.B))) {
  const orig = d.step.bind(d);
  const s = { fired: false, healed: false, back: -1, f: 0, after: 0, changed: false, victims: [] };
  const first = ev.kind === 'killsave' ? savBytes(d[ev.victim]) : null;
  const sides = ev.sides ?? { 'cut-guest': ['B'], 'cut-host': ['A'], 'cut-both': ['A', 'B'] }[ev.kind];
  const half = ev.kind === 'half';
  let quiet = 0;
  d.step = async (n) => {
    for (let left = n; left > 0; left -= 2) {
      const k = Math.min(2, left);
      await orig(k);
      s.f += k;
      if (!s.fired) {
        if (ev.kind === 'killsave') {
          if (!s.changed) { s.changed = !savBytes(d[ev.victim]).equals(first); continue; }
          s.after += k;
          if (s.after < ev.at) continue;
        } else if (s.f < ev.at) continue;
        s.fired = true; s.firedAt = s.f;
        if (half) { quiet = Date.now(); for (const w of sides) d.net.blackhole(d[w]); }
        else if (sides) for (const w of sides) d.net.down(d[w]);
        else { await kill9(d[ev.victim]); d.step = orig; throw new Killed(); }
      } else if (sides && !s.healed) {
        if (s.f - s.firedAt >= ev.cut) {
          if (half) { await sleep(Math.max(0, quiet + SEAT_SILENT_MS + 500 - Date.now())); for (const w of sides) d.net.orphan(d[w]); }
          else for (const w of sides) d.net.up(d[w]);
          s.healed = true; s.healedAt = s.f;
        }
      } else if (s.healed && s.back < 0 && s.f % 30 === 0) {
        if (await together()) s.back = s.f - s.healedAt;
      }
    }
  };
  return { s, disarm: () => { d.step = orig; }, sides };
}

export async function press(d, keys) {
  for (const [e, k] of keys) if (k) await e.keys(k);
  await d.step(4);
  for (const [e, k] of keys) if (k) await e.keys(0);
  await d.step(14);
}

// Until both games are free, in the overworld, with no return to a save pending: A in battles (the strong lead wins) and on texts,
// B/A elsewhere. A game the mod sends back to the joint save gets A on the text, then CONTINUE. Returns { ok, reloaded }.
export async function settle(d, from, rounds = 900, each = async () => {}) {
  const reloaded = {}, done = {}, tries = {};
  let calm = 0;
  for (let i = 0; i < rounds; i++) {
    const keys = [];
    let free = 0;
    for (const e of d.all) {
      await each(e, i);
      const must = (await lua(e, 'coop.client.must_reload')) === 'true';
      if (must || e.hasLog(msgRe('note.cp_peer_back'), from[e.name])) reloaded[e.name] = true;
      const over = await inOverworld(e), l = await look(e);
      if (l.free && !must && !(reloaded[e.name] && !done[e.name] && !over)) { free++; keys.push([e, 0]); }
      else if (reloaded[e.name] && !done[e.name] && !over && !l.bat) {
        // the wait for its title may run out while its last battle screen waits for the other game's keys: it is tried again, three times
        if ((await continueAndSettle(d, e)) >= 0) done[e.name] = 'ok'; else if ((tries[e.name] = (tries[e.name] ?? 0) + 1) >= 3) done[e.name] = 'failed';
        keys.push([e, 0]);
      }
      // (a game that must go back gets B only: it reads the mod's text and leaves a start menu on SAVE, which A would open again and again)
      else keys.push([e, l.bat || (!must && i % 3 === 2) ? KEY.A : KEY.B]);
    }
    if (free === d.all.length && (await allSynced(d))) { if (++calm >= 3) return { ok: true, reloaded, done }; await d.step(30); continue; }
    calm = 0;
    await press(d, keys);
  }
  return { ok: false, reloaded, done };
}

export const allSynced = async (d) => { for (const e of d.all) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };

// what the mod holds in a game that did not get free
const HELD = `local c = coop.client
  return string.format("installed=%s box_idle=%s cb1=%08x pending=%s locked=%s aborting=%s cmd=%s trade=%s pause_cp=%s", tostring(require("lib.loader").installed(c.env)), tostring(c.box:idle()),
    c.env.mem.read32(require("data.symbols").addr.gMain), tostring(c.pending ~= nil), tostring(c.pair.locked), tostring(c.pair.aborting), tostring(c.box:u8("CMD")),
    c.trade.s and (tostring(c.trade.s.kind) .. "/" .. tostring(c.trade.s.role)) or "-", tostring(c.cp_expect ~= nil))`;

export const where = async (e) => {
  const l = await look(e), p = await pos(e);
  return `${e.name}: ${p ? `${p.group}:${p.map}(${p.x},${p.y})` : 'no position'} free ${l.free} bat ${l.bat} cb2 ${(await cb2(e)).toString(16)} status ${l.status} lock ${l.lock}; ` +
    `room ${await lua(e, 'coop.client.room')} in_room ${await lua(e, 'coop.client.in_room')} partner ${await lua(e, 'coop.client.partner_present')} synced ${await lua(e, 'coop.client:_synced()')} ` +
    `must_reload ${await lua(e, 'coop.client.must_reload')} pair ${await lua(e, 'coop.client.pair and coop.client.pair.state')} ${await e.lua(HELD)}; log: ${e.logs.filter((x) => !x.startsWith('__EVAL__')).slice(-6).join(' / ')}`;
};

// ---- phases -----------------------------------------------------------------------------------

export const strong = (species) => ({ species, level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair?.strong,
  // Radical Red: a given Pokémon counts as traded and a level 50 one mostly disobeys ("won't obey!"), so a battle cut off by
  // the network may not end inside the rounds of settle; at level 10 (same HP and stats) it obeys
  ...(REC.id === 'rr41' ? { level: 10, exp: 1000 } : {}) });

async function prepare(states, phase) {
  const state = phase === 'trainer' ? states.route102 : states.littleroot;
  const d = await Duo.start({ stateA: state, stateB: state });
  await d.connect();
  await givePokemon(d.A, strong(SPECIES.TREECKO));
  await givePokemon(d.B, strong(SPECIES.MUDKIP));
  if (phase === 'battle') await bothToRoute101(d);
  else if (phase === 'trainer' && PLACE.pair?.sight) {
    await teleport(d, d.B, ...PLACE.pair.sight.b);
    await teleport(d, d.A, ...PLACE.pair.sight.at);
  } else if (phase !== 'trainer') {
    // side by side, not on one tile
    const p = await pos(d.A);
    await warpVia(d.B, p.group, p.map, p.x + 1, p.y, { adv: (n) => d.step(n) });
  }
  await d.step(60);
  return d;
}

// short walks of either player, kept in a box around where it started (the town's edges have their own scenes)
async function walking(d, r, over) {
  const home = { A: await pos(d.A), B: await pos(d.B) };
  for (let i = 0; i < 400 && !over(); i++) {
    const who = r() < 0.5 ? 'A' : 'B', p = await pos(d[who]), h = home[who];
    const dirs = ['LEFT', 'RIGHT', 'UP', 'DOWN'].filter((x) => !p || !h || p.map !== h.map ||
      !((x === 'LEFT' && p.x <= h.x - 2) || (x === 'RIGHT' && p.x >= h.x + 2) || (x === 'UP' && p.y <= h.y - 1) || (x === 'DOWN' && p.y >= h.y + 1)));
    await d.walk(d[who], dirs[Math.floor(r() * dirs.length)], 1);
  }
}

// A on whoever is not free until both are free and no pair battle runs
async function fighting(d, rounds = 500) {
  for (let i = 0; i < rounds; i++) {
    const keys = [];
    for (const e of [d.A, d.B]) keys.push([e, (await look(e)).free ? 0 : KEY.A]);
    if (!keys[0][1] && !keys[1][1] && (await lua(d.A, 'coop.client.pair.state')) === 'nil') return;
    await press(d, keys);
  }
}

async function trainerFight(d) {
  for (const [dir, n] of PLACE.pair?.sight?.walk ?? PLACE.trainer.sight) await d.walk(d.A, dir, n);
  await d.step(120);
  await fighting(d);
}

// ---- one event --------------------------------------------------------------------------------

async function event(t, states, ev) {
  const what = `event ${ev.i} (${ev.phase}, ${ev.kind}${ev.kind.startsWith('cut') ? ` ${ev.cut} frames` : ` ${ev.victim}`})`;
  const repro = `COOP_STORM_SEED=${SEED} COOP_STORM_EVENTS=${EVENTS} COOP_STORM_PHASES=${PHASES.join(',')} COOP_STORM_ONLY=${ev.i}${process.env.COOP_NET ? ` COOP_NET=${process.env.COOP_NET}` : ''} node harness/run.mjs connection-storm`;
  const r = rng(ev.sub), bad = [], notes = [];
  let d, armed, dead;
  try {
    d = await prepare(states, ev.phase);
    const checkpoints = watchCheckpoints(d);
    if ((await d.until(() => synced(d), { max: 1200 })) < 0) throw new Error('baseline: the pair never synced');
    const code = await lua(d.A, 'coop.client.room');
    const first = await saveFromMenu(d, d[ev.saver]);
    await d.until(async () => (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && (await synced(d)), { max: 1800 });
    if (first.frames < 0 || (await joint(d.A)) !== 1 || (await joint(d.B)) !== 1) throw new Error(`baseline: no joint save (A ${await joint(d.A)}, B ${await joint(d.B)})`);
    await d.step(240); // the save file and the checkpoint reach the disk
    const saved = { A: await snap(d.A), B: await snap(d.B) };
    for (const e of [d.A, d.B]) { // what is held is now ahead of what is saved, so a mix of the two shows
      await e.lua(`coop.client.save:set_money(${saved[e.name].money + 100 + Math.floor(r() * 900)})`);
      await giveItem(e, POTION, 1 + Math.floor(r() * 3));
    }
    await d.step(30);
    const held = { A: await snap(d.A), B: await snap(d.B) };
    const game = loadGame(REC.id);
    const base = new Set(sharedDiff(game, await story(d.A), await story(d.B)));
    const from = { A: d.A.logs.length, B: d.B.logs.length };

    // the activity, with the event armed
    if (ev.phase === 'battle') {
      if ((await encounter(d, d.A)) < 0) throw new Error('no wild encounter in 150 legs');
    }
    armed = arm(d, ev);
    const over = () => armed.s.fired && (!armed.sides || armed.s.healed);
    let deadLogs = null;
    try {
      if (ev.phase === 'walk') await walking(d, r, over);
      else if (ev.phase === 'battle') await fighting(d);
      else if (ev.phase === 'trainer') await trainerFight(d);
      else await saveFromMenu(d, d[ev.saver]);
      // the activity ended first: go on until the event has happened (and the network is back)
      for (let i = 0; i < 100 && !over(); i++) await d.step(30);
    } catch (x) {
      if (!(x instanceof Killed)) throw x;
    }
    if (!armed.s.fired) { armed.disarm(); throw new Error(ev.kind === 'killsave' ? 'the save never changed the .sav' : 'the event never fired'); }
    notes.push(`fired at frame ${armed.s.firedAt}`);

    if (!armed.sides) {
      const old = d[ev.victim];
      dead = old;
      armed.disarm();
      deadLogs = luaErrors(old, from[ev.victim]);
      const sp = savProblem(old);
      if (sp) bad.push(`right after the kill: ${sp}`);
      bad.push(...cpProblems(old).map((x) => `right after the kill: ${x}`));
      // the system closes a killed process's connections: the proxy's end too, which with a simulated delay would otherwise wait for a
      // frame of the dead emulator and never leave (the relay would answer the new process "room full")
      d.net.cut(old);
      d.ports.delete(old);
      const e = await Emu.start({ name: ev.victim, scripts: [LUA_MAIN], sav: old.sav });
      d[ev.victim] = e;
      d.ports.set(e, await d.net.portFor(e));
      if (ev.victim === 'B') d.port = d.ports.get(e);
      await checkpointsOn(e, { keep: true });
      await e.lua('coop.client:set_rule("dialogue", "either")');
      await e.lua('require("lib.partner").APART = false; return "ok"');
      if ((await continueAndSettle(d, e)) < 0) throw new Error(`${ev.victim} never got back into the game with CONTINUE`);
      from[ev.victim] = 0;
      await e.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(e)})`);
      const back = await d.until(async () => (await connected(d.A)) && (await connected(d.B)), { max: LIMIT });
      if (back < 0) bad.push(`not connected ${LIMIT} frames after ${ev.victim} joined again`); else notes.push(`together ${back} frames after the join`);
      await d.step(600); // the partner's game may be sent back to the joint save: give it time to say so
    } else if (armed.s.back < 0) {
      const back = await d.until(async () => (await connected(d.A)) && (await connected(d.B)), { max: LIMIT });
      armed.disarm();
      if (back < 0) bad.push(`not connected again ${LIMIT} frames after the network came back`);
    } else {
      armed.disarm();
      notes.push(`together ${armed.s.back} frames after the network came back`);
      if (armed.s.back > LIMIT) bad.push(`together only ${armed.s.back} frames after the network came back`);
    }

    const s = await settle(d, from);
    if (!s.ok) bad.push(`not both free and synced: ${await where(d.A)} | ${await where(d.B)}`);
    await d.step(300);
    const errs = [...(deadLogs ?? []), ...luaErrors(d.A, from.A), ...luaErrors(d.B, from.B)];
    if (errs.length) bad.push(`Lua error: ${errs.slice(0, 3).join(' / ')}`);
    const diff = sharedDiff(game, await story(d.A), await story(d.B)).filter((x) => !base.has(x));
    if (diff.length) bad.push(`shared story differs: ${diff.slice(0, 8).join(' ')}`);

    const inBattle = ev.phase === 'battle' || ev.phase === 'trainer';
    const now = { A: await snap(d.A), B: await snap(d.B) };
    // the states a game may be in, by name: the same name for both games is one common point
    const points = (w) => {
      const atHand = { s: held[w], exact: false, battle: inBattle, name: 'what it held' };
      if (armed.sides) return [atHand];
      const list = [{ s: saved[w], exact: true, battle: false, name: 'the joint save' }];
      if (ev.phase === 'save') list.push({ s: { ...held[w], joint: 2 }, exact: true, battle: false, name: 'the save being made' });
      for (const [id, st] of Object.entries(checkpoints[w])) list.push({ s: st, exact: true, battle: false, name: `checkpoint ${id}` });
      if (w !== ev.victim) list.push(atHand);
      return list;
    };
    const at = {};
    for (const w of ['A', 'B']) {
      const may = points(w).map((m) => ({ m, why: differs(now[w], m.s, m) }));
      at[w] = may.filter((x) => !x.why.length).map((x) => x.m.name);
      if (!at[w].length) bad.push(`${w} is in no state it may be in: ${may.map((x) => `[vs ${x.m.name}: ${x.why.join(', ')}]`).join(' ')} now ${show(now[w])}`);
      else notes.push(`${w} = ${at[w].join(' = ')}${s.reloaded[w] ? ' (sent back)' : ''}`);
      if (armed.sides && s.reloaded[w]) bad.push(`a network cut sent ${w}'s game back to a save`);
      const sp = savProblem(d[w]);
      if (sp) bad.push(sp);
      bad.push(...cpProblems(d[w]));
    }
    // one game gone back and the other not is a mix of the pair; outside the save phase (two writes) there is no excuse
    if (!armed.sides && ev.phase !== 'save' && at.A.length && at.B.length) {
      const other = ev.victim === 'A' ? 'B' : 'A';
      if (!at[ev.victim].some((n) => at[other].includes(n))) bad.push(`the two games are not at one common point: A ${at.A.join('/')}, B ${at.B.join('/')}`);
    }
    const ja = await joint(d.A), jb = await joint(d.B);
    notes.push(`joint save A ${ja} B ${jb}`);
    // one game killed between the two writes cannot avoid a split; a network cut may not leave one either way
    if (ja !== jb && ev.phase !== 'save') bad.push(`the joint save numbers differ: A ${ja}, B ${jb}`);
  } catch (x) {
    bad.push(`${x.message?.split('\n')[0] ?? x}`);
    if (d && !d.A.dead && !d.B.dead) bad.push(`${await where(d.A)} | ${await where(d.B)}`);
  } finally {
    if (d && bad.length) notes.push(`logs in ${dump(d, `s${SEED}-e${ev.i}${process.env.COOP_NET ? '-net' : ''}`, dead ? { killed: dead } : {})}`);
    armed?.disarm();
    await d?.close();
  }
  t.check(`seed ${SEED} ${what}`, !bad.length, bad.length ? `frame ${ev.at}: ${bad.join(' ;; ')} ;; ${notes.join(', ')} ;; repro: ${repro}` : notes.join(', '));
}

export default async function (t, states) {
  const release = process.env.COOP_BENCH_HELD ? () => {} : await acquireSlots(1, { log: (m) => console.log(m) });
  try {
    for (const ev of plan()) {
      if (ONLY !== null && ev.i !== ONLY) continue;
      if (ev.phase === 'trainer' && PLACE.pairWhy) { t.note(`event ${ev.i}: no trainer pair on this game: ${PLACE.pairWhy}`); continue; }
      await event(t, states, ev);
    }
  } finally { release(); }
}
