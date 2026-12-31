#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { appendFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
process.env.COOP_BENCH_DIALOGUE = 'default';
if (arg('seed', null)) process.env.COOP_SEED = arg('seed', null);
const here = dirname(fileURLToPath(import.meta.url));
const S = await import('./lib/side-drive.mjs');
const P = await import('./lib/side-act.mjs');
const { readWorld, talkSpots, behavior } = await import('./lib/nav.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { LOCAL, KEY } = await import('./lib/emu.mjs');
const { REC } = await import('./lib/addr.mjs');
const { setFlag, clearFlag, pos } = await import('./lib/game.mjs');
const { teleport } = await import('./lib/story-case.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');
const { saveFromMenu, synced } = await import('./scenarios/joint-save.mjs');

const states = arg('states', null), only = arg('only', null)?.split(','), group = arg('group', null);
if (!states || !group) throw new Error('--states <dir> --group <name>');
const { THINGS } = await import(`./lib/side-things-${group}.mjs`);
const world = readWorld(loadGame(REC.id), 'frlg');
const RECORD = join(here, '..', 'private', 'docs', 'data', 'walk-branches-side.jsonl');
const commit = execSync('git log -1 --format=%h', { cwd: here, encoding: 'utf8' }).trim();
const mapOf = (name) => [...world.maps.values()].find((x) => x.name === name);
const TICKS_10 = 2, TICKS_60 = 12;

// The players' jobs, one key each per tick. A job: { k, gen, start: tick | 'after' (the other's jobs are over, both free) }
// `need`: the players who must be free for the run to be over (one in a battle never is)
async function run(d, jobs, { max = 3000, need = [0, 1] } = {}) {
  const state = jobs.map((j) => ({ ...j, done: false, quiet: 0, on: false }));
  let still = 0;
  const asked = [0, 0];
  for (let t = 0; t < max; t++) {
    const keys = [0, 0], busy = [false, false];
    for (const j of state) {
      if (j.done) continue;
      if (!j.on) {
        if (j.start === 'after') {
          if (state.some((o) => o !== j && o.k !== j.k && !o.done)) continue;
          j.quiet = (await P.free(d.all[1 - j.k])) && (await P.free(d.all[j.k])) ? j.quiet + 1 : 0;
          if (j.quiet < 10) continue;
        } else if (t < j.start) continue;
        j.on = true;
      }
      busy[j.k] = true;
      const r = await j.gen.next();
      if (r.done) j.done = true; else keys[j.k] = r.value;
    }
    // a player with nothing of its own to do reads the texts of a scene it was brought into (a shared scene: both press),
    // and gives its yes/no the answer of the one who started it, a moment later
    for (const k of [0, 1]) {
      if (busy[k]) continue;
      const own = d.idle && await d.idle(k, await P.screen(d.all[k]));
      if (typeof own === 'number') { keys[k] = own; continue; }
      if (t % 6) continue;
      const s = await P.screen(d.all[k]);
      asked[k] = s.yesno ? asked[k] + 1 : 0;
      if (!s.overworld || s.free || s.multi) continue;
      if (!s.yesno) keys[k] = KEY.A;
      else if (asked[k] > 4) keys[k] = d.said === false ? KEY.B : KEY.A;
    }
    await d.A.keys(keys[0]);
    await d.B.keys(keys[1]);
    if (state.every((j) => j.done)) {
      let all = true;
      for (const k of need) all = all && (await P.free(d.all[k]));
      still = all ? still + 1 : 0;
      if (still > 6) return true;
    }
    await d.step(P.TICK);
  }
  return false;
}

// a tile of Route 1's tall grass with grass on both sides (behavior 2, pret metatile_behaviors.h)
function grass() {
  const m = mapOf('Route1'), [g, n] = m.key.split('.').map(Number);
  for (let y = m.h - 1; y >= 0; y--) for (let x = 2; x < m.w - 2; x++) if ([x - 2, x - 1, x, x + 1, x + 2].every((i) => behavior(m, i, y) === 2)) return [g, n, x, y];
  throw new Error('no grass on Route 1');
}

// A way is a kind of timing, with an optional variant of the setup after '@' (the thing's own setup reads it from the way).
// A thing may also say: done(e), a player who has had it through the partner's scene does nothing of its own; max, ticks per
// part; mint: { way, leg }, the states of that passing way saved as after-<leg>, the start of the next step's thing.
async function one(thing, wayName) {
  const t0 = Date.now(), problems = [], notes = [];
  const [kind, variant] = wayName.split('@');
  const m = mapOf(thing.map);
  if (!m) throw new Error(`no map ${thing.map}`);
  let target;
  if (thing.lid !== undefined) target = m.objects.find((o) => o.lid === thing.lid);
  else target = { x: thing.at[0], y: thing.at[1] };
  // a tile somebody else stands on is no place to talk from
  const places = thing.spots ?? talkSpots(world, m, target.x, target.y).filter((p) => !m.objects.some((o) => o.x === p.x && o.y === p.y));
  if (!places.length) throw new Error(`no tile to use ${thing.id} from`);
  const spots = [places[0], places[1] ?? places[0]];
  const group_ = Number(m.key.split('.')[0]), num = Number(m.key.split('.')[1]);
  const flags = Object.keys(thing.flags ?? {}).map(Number);
  const setup = async (e, k, d) => {
    for (const f of thing.clear ?? []) await clearFlag(e, f);
    for (const f of thing.set ?? []) await setFlag(e, f);
    await thing.setup?.({ e, k, d, way: wayName });
  };
  const { d } = await S.open({ from: join(states, `after-${thing.leg ?? 'home'}`), world, m, target, spots: spots, setup });
  const out = join(LOCAL, 'walk', 'side', `${thing.id}-${wayName}`);
  try {
    const before = [await P.held(d.A, flags), await P.held(d.B, flags)];
    const ctx = (k, extra = {}) => ({
      e: d.all[k], k, d, dir: spots[k].dir, spot: spots[k], thing, way: wayName, asked: 0, notes,
      answers: [...(extra.answers ?? thing.answers ?? [])], ...extra,
    });
    const back = async (k) => teleport(d, d.all[k], group_, num, spots[k].x, spots[k].y);
    // a player a shared scene walked elsewhere is put back before its own turn (invented, as the first placing)
    const job = (k, start, extra) => {
      const act = thing.act(ctx(k, extra));
      const gen = (async function* () {
        if (await thing.done?.(d.all[k])) return;
        const p = start === 'after' && await pos(d.all[k]);
        if (p && (p.x !== spots[k].x || p.y !== spots[k].y)) await back(k);
        yield* act;
      })();
      return { k, start, gen };
    };
    const nothingYet = async (label) => {
      for (const [k, e] of d.all.entries()) {
        const c = P.changed(before[k], await P.held(e, flags));
        delete c.boxed;
        if (Object.keys(c).length) problems.push(`${'AB'[k]}: ${label}, yet ${P.canon(c)}`);
      }
    };
    const go = async (jobs, label, opts) => { if (!(await run(d, jobs, { max: thing.max, ...opts }))) problems.push(`${label}: not over in time`); };

    // B's turn; A's again first where A's own press had to wait for the partner
    const again = async (label) => {
      const waited = !Object.keys(P.changed(before[0], await P.held(d.A, flags))).length;
      if (waited) notes.push('A waited for the partner');
      await go(waited ? [job(0, 0), job(1, 'after')] : [job(1, 'after')], label);
    };

    const rejoin = async () => {
      if ((await d.until(() => synced(d), { max: 3600 })) < 0) problems.push('not in step again after the cut');
      await d.step(200);
    };
    const reload = async () => {
      await d.step(200);
      const s = await saveFromMenu(d, d.A);
      if (!s.asked || s.frames < 0) problems.push('the joint save does not end');
      await d.A.reset(); await d.B.reset();
      for (const e of d.all) {
        if (e === d.B && (await d.until(() => P.free(e), { max: 900 })) >= 0) continue;
        if ((await continueGame(d, e)) < 0) problems.push(`${e.name}: no Continue`);
      }
      for (let i = 0; i < 200 && !((await P.free(d.A)) && (await P.free(d.B))); i++) for (const e of d.all) await e.press(KEY.B, 4, 30);
      // a long recap ("Previously on your quest...") plays on a screen that reads as free: B skips it
      for (let i = 0; i < 60 && !(await synced(d)); i++) for (const e of d.all) await e.press(KEY.B, 4, 30);
      if (!(await synced(d))) problems.push('not in step after Continue');
    };
    // B into the grass of Route 1 and a wild battle; `flee` runs from it
    const intoBattle = async () => {
      await teleport(d, d.B, ...grass());
      await d.step(120);
      const fight = (async function* () {
        for (let i = 0; i < 600; i++) {
          const s = await P.screen(d.B);
          if (!s.overworld) break;
          yield i % 24 < 12 ? KEY.LEFT : KEY.RIGHT;
        }
      })();
      await go([{ k: 1, start: 0, gen: fight }], 'B into the grass', { need: [] });
      await d.step(400);
      if ((await P.screen(d.B)).overworld) problems.push('setup: no wild battle for B');
    };
    const flee = async () => {
      const run_ = (async function* () {
        for (let i = 0; i < 200; i++) {
          if ((await P.screen(d.B)).free) return;
          const b = await S.actionBattler(d.B);
          if (b < 0) { yield* P.tap(KEY.B, 3); continue; }
          const cur = await d.B.r8(S.CURSOR + b);
          yield* P.tap(!(cur & 1) ? KEY.RIGHT : !(cur & 2) ? KEY.DOWN : KEY.A, 4);
        }
      })();
      await go([{ k: 1, start: 0, gen: run_ }], 'B runs');
    };

    if (thing.play) await thing.play({ d, kind, ctx, go, notes, problems, mapOf, rejoin, reload, intoBattle, flee });
    else if (kind === 'turns') await go([job(0, 0), job(1, 'after')], 'turns');
    else if (kind === 'same') await go([job(0, 0), job(1, 0)], 'same frame');
    else if (kind === 'late10') await go([job(0, 0), job(1, TICKS_10)], 'B 10 frames late');
    else if (kind === 'late60') await go([job(0, 0), job(1, TICKS_60)], 'B 60 frames late');
    else if (kind === 'first-b') await go([job(1, 0), job(0, 'after')], 'B first');
    else if (kind === 'menu') {
      let over = false;
      const a = thing.act(ctx(0));
      const mine = (async function* () { yield* P.wait(8); yield* a; over = true; })();
      const theirs = (async function* () {
        yield* P.tap(KEY.START, 8);
        for (let i = 0; i < 160 && !over; i++) yield 0;
        if (!over) notes.push('A waited for B to close the menu');
        for (let i = 0; i < 40 && !(await P.free(d.B)); i++) yield* P.tap(KEY.B, 6);
      })();
      await go([{ k: 0, start: 0, gen: mine }, { k: 1, start: 0, gen: theirs }], 'B in the menu');
      await go([job(1, 'after')], 'B after its menu');
    } else if (kind === 'battle') {
      await intoBattle();
      await go([job(0, 0)], 'A with B in a battle', { need: [0] });
      await flee();
      await back(1);
      await d.step(200);
      await again('B after its battle');
    } else if (kind === 'town') {
      await teleport(d, d.B, 3, 0, 12, 12); // Pallet Town
      await d.step(200);
      await go([job(0, 0)], 'A with B in Pallet Town');
      await d.step(200);
      await back(1);
      await d.step(200);
      await again('B once there');
    } else if (kind === 'noYes' || kind === 'noYesSwap') {
      // Swap: B goes first.
      const order = kind === 'noYesSwap' ? [1, 0] : [0, 1];
      for (const k of order) {
        // a shared scene gave B its own while A was asked: nothing left to say No to
        const second = k !== order[0];
        const had = second && await P.held(d.all[k], flags);
        // by what B holds, or by a once-only flag of the thing that A's scene has already set for B (a move, not an item)
        if (second && (await thing.done?.(d.all[k]) || P.changed(before[k], had).bag || Object.entries(thing.flags ?? {}).some(([f, v]) => v && had.flags[f]))) { notes.push(`${'AB'[k]} had it from the scene the other started`); break; }
        const c = ctx(k, { answers: thing.no ?? [false] });
        const p = await pos(d.all[k]);
        notes.push(`${'AB'[k]} is asked from ${p.x},${p.y}`);
        if (p.x !== spots[k].x || p.y !== spots[k].y) await back(k);
        await d.step(100);
        await go([{ k, start: 0, gen: thing.act(c) }], `${'AB'[k]} says No`);
        if (!c.asked) problems.push(`${'AB'[k]}: was never asked`);
        await d.step(100);
        if (!second) await nothingYet('said No');
        await go([job(k, 'after')], `${'AB'[k]} says Yes`);
        notes.push(`after ${'AB'[k]}'s Yes: ${(await Promise.all(d.all.map(async (e) => P.canon((await P.held(e, flags)).flags)))).join(' ')}`);
        await d.step(200);
      }
    } else if (kind === 'full') {
      await thing.fill(ctx(0));
      const filled = await P.held(d.A, flags);
      await go([job(0, 0)], 'A with no room');
      await d.step(200);
      const c = P.changed(filled, await P.held(d.A, flags));
      if (Object.keys(c).length) problems.push(`A: no room, yet ${P.canon(c)}`);
      for (const f of flags) if ((await S.flag(d.A, f)) !== before[0].flags[f]) problems.push(`A: flag ${f.toString(16)} moved with no room`);
      await thing.unfill(ctx(0));
      await go([job(0, 0), job(1, 'after')], 'once there is room');
      await d.step(900); // a delivery with no room is tried again on a timer
    } else if (kind === 'fullPartner') {
      await thing.fill(ctx(1));
      await go([job(0, 0)], 'A, with no room in B');
      await d.step(300);
      await thing.unfill(ctx(1));
      await go([job(1, 'after')], 'B once there is room');
      await d.step(900);
    } else if (kind === 'cut') {
      let cutDone = false;
      const inner = thing.act(ctx(0));
      let shown = 0;
      const a = (async function* () {
        for (let r = await inner.next(); !r.done; r = await inner.next()) {
          shown = (await P.free(d.A)) ? 0 : shown + 1;
          if (!cutDone && shown >= (thing.cutAt ?? 6)) { cutDone = true; d.net.cut(d.B); }
          yield r.value;
        }
      })();
      await go([{ k: 0, start: 0, gen: a }], 'A while B is cut off');
      if (!cutDone) problems.push('setup: nothing was open to cut');
      await d.step(300);
      await rejoin();
      await go([job(1, 'after')], 'B once back');
    } else if (kind === 'reopen') {
      await go([job(0, 0)], 'A');
      await reload();
      await go([job(1, 'after')], 'B after Continue');
    } else throw new Error(`no way ${wayName}`);

    if (variant === 'lostBoth' && thing.heal) { // lost by both: nothing counts, and it can be done again
      await d.step(900);
      for (const [k, e] of d.all.entries()) {
        if (!(await P.free(e))) problems.push(`${'AB'[k]}: not free after losing`);
        if (await thing.done?.(e)) problems.push(`${'AB'[k]}: counted as done after a lost battle`);
        await thing.heal({ e, k });
        await back(k);
      }
      await d.step(200);
      await go([job(0, 0), job(1, 'after')], 'again after losing');
    }

    await thing.after?.({ d, variant, ctx, go, notes, problems });

    await d.step(400);
    const after = [await P.held(d.A, flags), await P.held(d.B, flags)];
    const got = [];
    for (const [k, e] of d.all.entries()) {
      const who = 'AB'[k], c = P.changed(before[k], after[k]);
      const want = typeof thing.gain === 'function' ? thing.gain(k, wayName) : thing.gain;
      if (variant?.startsWith('lost')) delete c.money;
      for (const x of thing.ignore ?? []) delete c[x];
      thing.luck?.(c); // what chance adds to it
      if (!P.same(c, want)) problems.push(`${who}: got ${P.canon(c)}, expected ${P.canon(want)}`);
      for (const f of flags) if (after[k].flags[f] !== thing.flags[f]) problems.push(`${who}: flag ${f.toString(16)} is ${after[k].flags[f]}`);
      if (!(await P.free(e))) problems.push(`${who}: not free at the end`);
      await thing.check?.({ e, k, problems, before: before[k], after: after[k] });
      got.push(`${who} ${P.canon(c)} ${after[k].pos}`);
    }
    const minus = (a, b) => a.filter((x) => !b.includes(x));
    const diff = [...minus(after[0].story, after[1].story).map((x) => `A ${x}`), ...minus(after[1].story, after[0].story).map((x) => `B ${x}`)];
    if (diff.length) problems.push(`stories differ: ${diff.slice(0, 8).join(' ')}`);
    problems.push(...S.errors(d));
    if (problems.length && kind.startsWith('full')) { // does a rejoin bring what is owed?
      d.net.cut(d.B);
      await d.step(300);
      await d.until(() => synced(d), { max: 3600 });
      await d.step(1500);
      const later = [await P.held(d.A, flags), await P.held(d.B, flags)];
      notes.push(...later.map((h, k) => `${'AB'[k]} after a rejoin: ${P.canon(P.changed(before[k], h))} flags ${flags.map((f) => h.flags[f]).join('')}`));
    }
    const result = problems.length ? 'FAIL' : 'pass', seconds = Math.round((Date.now() - t0) / 1000);
    appendFileSync(RECORD, `${JSON.stringify({ thing: thing.id, way: wayName, ...(REC.id === 'bpre' ? {} : { game: REC.id }), commit, result, seconds, setup: `teleport, ${thing.invented ?? 'flags and bag set'}`, ...(notes.length && { notes: notes.slice(0, 4) }), ...(problems.length && { problems: problems.slice(0, 4) }) })}\n`);
    console.log(`${thing.id}/${wayName} ${result} ${seconds}s ${problems.join('; ').slice(0, 400)}${notes.length ? ` [${notes.join('; ').slice(0, 300)}]` : ''}`);
    if (problems.length) {
      console.log(`  ${got.join(' | ').slice(0, 300)}`);
      mkdirSync(out, { recursive: true });
      writeFileSync(join(out, 'run.log'), [`${problems.join('\n')}`, ...got, ...notes, ...d.all.flatMap((e) => [`== ${e.name}`, ...e.logs.filter((l) => !l.startsWith('@@')).slice(-80)])].join('\n'));
      for (const e of d.all) { await e.shot(join(out, `${e.name}.png`)); await e.save(join(out, `${e.name}.ss0`)); }
    } else if (thing.mint?.way === wayName) {
      for (const [k, e] of d.all.entries()) await e.save(join(states, `after-${thing.mint.leg}-${'AB'[k]}.ss0`));
    }
  } finally { await d.close(); }
}

for (const thing of THINGS) {
  for (const key of thing.ways) {
    if (only && !only.includes(thing.id) && !only.includes(`${thing.id}/${key}`)) continue;
    try { await one(thing, key); } catch (e) { console.log(`${thing.id}/${key} ERROR ${e.stack.split('\n').slice(0, 4).join(' | ').slice(0, 400)}`); }
  }
}
process.exit(0);
