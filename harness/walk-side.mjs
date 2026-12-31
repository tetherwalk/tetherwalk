#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { appendFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';

const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : fallback; };
process.env.COOP_BENCH_DIALOGUE = 'default';
const here = dirname(fileURLToPath(import.meta.url));
const { THINGS, WAYS } = await import('./lib/side-points.mjs');
const S = await import('./lib/side-drive.mjs');
const { readWorld } = await import('./lib/nav.mjs');
const { loadGame } = await import('../tools/story-lib.mjs');
const { LOCAL } = await import('./lib/emu.mjs');
const { REC, dataFile } = await import('./lib/addr.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');
const { saveFromMenu, synced } = await import('./scenarios/joint-save.mjs');

const states = arg('states', null), only = arg('only', null)?.split(',');
if (!states) throw new Error('--states <dir>');
const world = readWorld(loadGame(REC.id), 'frlg');
const RECORD = join(here, '..', 'private', 'docs', 'data', 'walk-branches-side.jsonl');
const commit = execSync('git log -1 --format=%h', { cwd: here, encoding: 'utf8' }).trim();
// a one-time script's own flag (lua/data/bpre/onetime.lua) says it is done: cleared with the object's
const ONETIME = new Map([...readFileSync(dataFile('onetime.lua'), 'utf8').matchAll(/\{ (0x[0-9A-F]+), (0x[0-9A-F]+), \d+ \}/g)].map((x) => [Number(x[1]), Number(x[2])]));
const DIR_OF = (from, to) => (to.x > from.x ? 'RIGHT' : to.x < from.x ? 'LEFT' : to.y > from.y ? 'DOWN' : 'UP');
const minus = (a, b) => { const left = [...b]; return a.filter((x) => { const i = left.indexOf(x); if (i < 0) return true; left.splice(i, 1); return false; }); };

async function one(thing, key) {
  const way = WAYS[key], m = [...world.maps.values()].find((x) => x.name === thing.map), obj = m.objects.find((o) => o.lid === thing.lid);
  const t0 = Date.now(), problems = [];
  const { d, at } = await S.open({ from: join(states, `after-${thing.leg}`), world, m, target: obj, cleared: [obj.flag, ONETIME.get(obj.script)].filter(Boolean), give: [[1, 2]] });
  const out = join(LOCAL, 'walk', 'side', `${thing.id}-${key}`);
  try {
    const plan = way.plan.map((p, k) => ({ ...p, dir: DIR_OF(at[k], obj) }));
    for (const [k, e] of d.all.entries()) {
      if (way.weaken === k || way.weaken === 'both') await S.weaken(e);
      if (!(await S.shown(e, obj.lid))) problems.push(`${e.name}: not on screen before`);
    }
    const before = [await S.held(d.A), await S.held(d.B)];
    let first = null;
    if (way.cut) {
      first = await S.play(d, [plan[0], { ...plan[1], start: null }]);
      if (!first.ok) problems.push(`before the cut: ${first.why}`);
      d.net.cut(d.B);
      await d.step(300);
      if ((await d.until(() => synced(d), { max: 3600 })) < 0) problems.push('not in step again after the cut');
      plan[0] = { ...plan[0], start: null };
      plan[1] = { ...plan[1], start: 0 };
    }
    const r = await S.play(d, plan, { shownFor: (e) => S.shown(e, obj.lid) });
    if (first) for (const [k, s] of r.st.entries()) { s.battled ||= first.st[k].battled; s.threw ||= first.st[k].threw; }
    if (!r.ok) problems.push(`${r.why} (A ${JSON.stringify(r.st[0])}, B ${JSON.stringify(r.st[1])})`);
    if (way.reopen) {
      const s = await saveFromMenu(d, d.A);
      if (!s.asked || s.frames < 0) problems.push('the joint save does not end');
      await d.A.reset(); await d.B.reset();
      for (const e of d.all) {
        if (e === d.B && (await d.until(() => S.free(e), { max: 900 })) >= 0) continue;
        if ((await continueGame(d, e)) < 0) problems.push(`${e.name}: no Continue`);
      }
      for (let i = 0; i < 200 && !((await S.free(d.A)) && (await S.free(d.B))); i++) for (const e of d.all) await e.press(S.KEY.B, 4, 30);
      if ((await d.until(() => synced(d), { max: 1800 })) < 0) problems.push('not in step after Continue');
    }
    await d.step(300);
    const after = [await S.held(d.A), await S.held(d.B)];
    const got = [];
    for (const [k, e] of d.all.entries()) {
      const p = way.plan[k], who = 'AB'[k], b = before[k], a = after[k], s = r.st[k];
      const gained = a.party.length + a.boxed - b.party.length - b.boxed;
      const want = s.threw ? 1 : 0;
      if (gained !== want) problems.push(`${who}: ${gained} Pokemon gained, ${want} expected`);
      // a player's flag is set only by a battle of their own: otherwise the Pokemon was taken from them unfought
      const flagged = await S.flag(e, obj.flag);
      if (flagged && !s.battled) problems.push(`${who}: its flag is set and it never had a battle for it`);
      if (!flagged && s.battled && ((p.outcome === 'catch' && thing.stays !== REC.id) || p.outcome === 'beat')) problems.push(`${who}: its flag is not set after ${p.outcome}`);
      if (!flagged && !(await S.shown(e, obj.lid)) && !way.reopen && !s.battled) problems.push(`${who}: the Pokemon is gone from its screen without a turn`);
      // Together: a story moment waits for a partner who is elsewhere (docs/settings.md, Story)
      const waits = e.logs.some((l) => l.includes('the story only goes on together'));
      if (p.start !== null && !s.battled && !flagged && !waits) problems.push(`${who}: never got a battle (${s.nothing ? 'the press did nothing' : 'no turn'})`);
      if (p.outcome !== 'lose' && minus(b.party, a.party).length) problems.push(`${who}: party ${b.party} -> ${a.party}`);
      if (p.outcome !== 'lose' && a.money < b.money) problems.push(`${who}: money ${b.money} -> ${a.money}`);
      if (!(await S.free(e))) problems.push(`${who}: not free at the end`);
      got.push(`${who} +${gained} flag ${flagged} ${a.pos} money ${a.money - b.money} bag -[${minus(b.bag, a.bag)}] +[${minus(a.bag, b.bag)}]`);
    }
    const [sa, sb] = after.map((x) => x.story), diff = [...minus(sa, sb).map((x) => `A ${x}`), ...minus(sb, sa).map((x) => `B ${x}`)];
    if (diff.length) problems.push(`stories differ: ${diff.slice(0, 8).join(' ')}`);
    problems.push(...S.errors(d));
    const result = problems.length ? 'FAIL' : 'pass', seconds = Math.round((Date.now() - t0) / 1000);
    appendFileSync(RECORD, `${JSON.stringify({ thing: thing.id, way: way.name, ...(REC.id === 'bpre' ? {} : { game: REC.id }), commit, result, seconds, setup: 'teleport, object and one-time flags cleared, two Master Balls', ...(problems.length && { problems: problems.slice(0, 4) }) })}\n`);
    console.log(`${thing.id}/${key} ${result} ${seconds}s ${problems.join('; ').slice(0, 500)}\n  ${got.join(' | ')}\n  battles ${r.st.map((x) => `${!!x.battled}`)} pulled ${r.st.map((x) => !!x.pulled)} story-held ${d.all.map((e) => e.logs.some((l) => l.startsWith('story lock-step')))}`);
    if (problems.length) {
      mkdirSync(out, { recursive: true });
      writeFileSync(join(out, 'run.log'), [`${problems.join('\n')}`, ...got, JSON.stringify(r.st), ...d.all.flatMap((e) => [`== ${e.name}`, ...e.logs.slice(-80)])].join('\n'));
      for (const e of d.all) { await e.shot(join(out, `${e.name}.png`)); await e.save(join(out, `${e.name}.ss0`)); }
    }
  } finally { await d.close(); }
}

for (const thing of THINGS) {
  for (const key of thing.ways) {
    if (only && !only.includes(thing.id) && !only.includes(`${thing.id}/${key}`)) continue;
    try { await one(thing, key); } catch (e) { console.log(`${thing.id}/${key} ERROR ${e.stack.split('\n').slice(0, 3).join(' | ').slice(0, 400)}`); }
  }
}
process.exit(0);
