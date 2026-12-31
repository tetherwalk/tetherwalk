#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// Plays each line of a list of harness/side-askers.mjs with both players beside the person: A says No, A says Yes, B says Yes.
// Both must be able to walk afterwards; each answer's line shows what moved in each game (bag, party, money, flags, variables).
import { mkdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { familyOfGame, ownFlags, parseRef, parseSlice, readingChanges, sliceOf } from './lib/side-sweep.mjs';

const USAGE = 'node harness/side-sweep.mjs --game rr41|bpre|bpee --list <file> --from <state prefix> [--slice i/n] [--seed N] [--fresh] [--out <folder>]';
const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
const game = arg('game', null), list = arg('list', null), from = arg('from', null);
if (!game || !list || !from) throw new Error(USAGE);
if (arg('seed', null)) process.env.COOP_SEED = arg('seed', null);

const { KEY, LOCAL } = await import('./lib/emu.mjs');
const { REC, A, K, PLACE } = await import('./lib/addr.mjs');
if (REC.id !== game) throw new Error(`the ROM of the environment is ${REC.id}, not --game ${game}`);
const G = await import('./lib/game.mjs');
const P = await import('./lib/side-act.mjs');
const { open } = await import('./lib/side-drive.mjs');
const { readWorld, talkSpots } = await import('./lib/nav.mjs');
const { loadGame, readers } = await import('../tools/story-lib.mjs');
const { teleport } = await import('./lib/story-case.mjs');
const { beaten } = await import('./lib/side-things-sevii.mjs');

const pictures = arg('out', join(LOCAL, 'walk', 'side-sweep'));
const loaded = loadGame(game), world = readWorld(loaded, familyOfGame(game));
const FRESH = process.argv.includes('--fresh'); // whoever gave already gives again: the flags its script asks about and sets are cleared
const rom = { ...readers(loaded.rom), ...loaded.data };
const maps = [...world.maps.values()];
const EXT_FLAGS = PLACE.extFlags ?? 0;
const TURN_TICKS = 2600, AWAY_TICKS = 9000; // one conversation; longer while A is on another screen (a battle)

// ---------------------------------------------------------------- what each game holds
async function reading(e) {
  const sb1 = await P.sb1(e);
  return {
    flags: Buffer.from(await e.rr(sb1 + K.SB1_FLAGS, 0x120)),
    ext: EXT_FLAGS ? Buffer.from(await e.rr(EXT_FLAGS, 0x200)) : Buffer.alloc(0),
    vars: Buffer.from(await e.rr(sb1 + K.SB1_VARS, 0x200)),
  };
}
const snapshot = (d) => Promise.all(d.all.map(async (e) => ({ raw: await reading(e), held: await P.held(e, []) })));

function told(before, after) {
  const held = P.changed(before.held, after.held);
  const moved = readingChanges(before.raw, after.raw).slice(0, 24).join(',');
  const text = (Object.keys(held).length ? `${P.canon(held)} ` : '') + moved;
  return text || '-';
}

// ---------------------------------------------------------------- one conversation
// the key of a player who is only helping: it reads texts and repeats the other's yes/no once the box has waited
async function helperKey(d, o, t, asked) {
  const own = d.idle && await d.idle(o, await P.screen(d.all[o]));
  if (typeof own === 'number' && own) return own;
  if (t % 6) return 0;
  const s = await P.screen(d.all[o]);
  asked[o] = s.yesno ? asked[o] + 1 : 0;
  if (!s.overworld || s.free) return 0;
  if (s.multi) return KEY.B;
  if (!s.yesno) return KEY.A;
  if (asked[o] > 4) return d.said === false ? KEY.B : KEY.A;
  return 0;
}

// one talk of player k with this answer; the other only helps
async function turn(d, context, k, yes) {
  const c = { ...context(k), answers: [yes] };
  const talk = beaten(c);
  let done = false, still = 0, menus = '';
  const asked = [0, 0];
  c.multi = async function* () {
    menus += 'm';
    yield* P.choose(c.e, yes ? 0 : 1);
  };
  for (let t = 0; t < ((await P.screen(d.A)).overworld ? TURN_TICKS : AWAY_TICKS); t++) {
    const keys = [0, 0];
    if (!done) {
      const r = await talk.next();
      if (r.done) done = true;
      else keys[k] = r.value;
    }
    for (const o of [0, 1]) {
      if (o === k && !done) continue;
      keys[o] = await helperKey(d, o, t, asked);
    }
    // a menu that comes back for ever is answered No
    if (!done && c.asked > 12 && t > 900) c.answers = [false];
    await d.A.keys(keys[0]);
    await d.B.keys(keys[1]);
    if (done) {
      const bothFree = (await P.free(d.A)) && (await P.free(d.B));
      still = bothFree ? still + 1 : 0;
      if (still > 6) return { ok: true, menus, asked: c.asked };
    }
    await d.step(P.TICK);
  }
  const state = await Promise.all(d.all.map(async (e) => ((await P.free(e)) ? 'free' : 'HELD')));
  return { ok: false, menus, asked: c.asked, state };
}

// ---------------------------------------------------------------- one line of the list
async function walks(d, e) {
  const start = JSON.stringify(await G.pos(e));
  for (const key of [KEY.DOWN, KEY.LEFT, KEY.UP, KEY.RIGHT]) {
    e.keys(key);
    await d.step(24);
    e.keys(0);
    await d.step(16);
    if (JSON.stringify(await G.pos(e)) !== start) return true;
  }
  return false;
}

// Radical Red's Three Island Berry Forest (map 1.109) walks a first visitor in with a scene: a teleport there never arrives
// unless the variable that says it was seen is set (the script command setvar, then end)
async function skipForestEntrance(e, d) {
  await e.lua(`local mb=require('lib.mailbox');local base=mb.ADDR+mb.OFF.FOLLOW
    local b=string.pack('<BI2I2B',0x16,0x5139,1,2)
    for k=1,#b do coop.client.env.mem.write8(base+k-1,b:byte(k)) end
    coop.client.box:send({cmd=mb.CMD.SCENE,go=base})`);
  await d.step(30);
}

async function pictureBoth(d, ref) {
  mkdirSync(pictures, { recursive: true });
  for (const e of d.all) await e.shot(join(pictures, `${ref.replace('#', '_')}-${e.name}.png`));
}

async function answers(d, m, spots) {
  const [group, map] = m.key.split('.').map(Number);
  const notes = [];
  const context = (k) => ({ e: d.all[k], k, d, dir: spots[k].dir, spot: spots[k], thing: {}, way: 'x', asked: 0, notes });
  const out = [];
  let before = await snapshot(d);
  for (const [label, k, yes] of [['A-no', 0, false], ['A-yes', 0, true], ['B-yes', 1, true]]) {
    const at = await G.pos(d.all[k]);
    const moved = at.group !== group || at.map !== map || at.x !== spots[k].x || at.y !== spots[k].y;
    if (moved) await teleport(d, d.all[k], group, map, spots[k].x, spots[k].y);
    notes.length = 0;
    const r = await turn(d, context, k, yes);
    await d.step(120);
    const after = await snapshot(d);
    const over = r.ok ? '' : ` NOTOVER(${r.state.join('/')})`;
    const said = notes.length ? ` (${notes.join('; ')})` : '';
    out.push(`${label}${over} q${r.asked}${r.menus} A[${told(before[0], after[0])}] B[${told(before[1], after[1])}]${said}`);
    before = after;
    if (!r.ok) return { out, over: false };
  }
  return { out, over: true };
}

async function play(line) {
  const { ref, name, lid } = parseRef(line);
  const started = Date.now();
  const m = maps.find((x) => x.name === name || `map${x.key}` === name || x.key === name);
  if (!m) return console.log(ref, 'NO MAP');
  const person = m.objects.find((x) => x.lid === lid);
  if (!person) return console.log(ref, 'NO PERSON');
  let d;
  try {
    const places = talkSpots(world, m, person.x, person.y).filter((p) => !m.objects.some((q) => q.x === p.x && q.y === p.y));
    if (!places.length) return console.log(ref, 'NO SPOT');
    const spots = [places[0], places[1] ?? places[0]];
    const setup = async (e, _k, duo) => {
      if (person.flag) await G.clearFlag(e, person.flag);
      if (FRESH) for (const f of ownFlags(person.script, rom)) await G.clearFlag(e, f);
      await P.setMoney(e, 500000);
      if (game === 'rr41' && m.key === '1.109') await skipForestEntrance(e, duo);
    };
    ({ d } = await open({ from, world, m, target: person, spots, setup }));
    const { out, over } = await answers(d, m, spots);
    if (!over) await pictureBoth(d, ref);
    else {
      const free = [await walks(d, d.all[0]), await walks(d, d.all[1])];
      if (!free[0] || !free[1]) {
        out.push(`WALK ${free.join('/')}`);
        await pictureBoth(d, ref);
      }
    }
    const seconds = Math.floor((Date.now() - started) / 1000);
    console.log(`${ref} f${(person.flag || 0).toString(16)} ${seconds}s | ${out.join(' | ')}`);
  } catch (e) {
    console.log(ref, 'ERROR', String(e.message).slice(0, 200));
  } finally {
    await d?.close?.();
  }
}

for (const line of sliceOf(readFileSync(list, 'utf8'), parseSlice(arg('slice', '0/1')))) await play(line);
console.log('END');
process.exit(0);
