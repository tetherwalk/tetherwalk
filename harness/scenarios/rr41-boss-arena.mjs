// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-boss-arena: the bench arena (harness/arena.mjs) on Radical Red's bosses, with the whole party the game gives them. arena-self-test
// plays the original games with parties of three at most, so nothing said whether a number measured on a Radical Red boss can be trusted.
// Both sides are the native AI, the player's party a mirror of the boss', and the mod's watch for the game's Toxic Debris soft-lock runs as it
// does in play (toxic-debris-soft-lock).
// (1) the eight gym leaders, five times, each in an emulator of its own: every battle ends, and the five rounds are the same battle by
//     battle (outcome, turns and frames);
// (2) the controls, which must come out different or (1) proves nothing: the same leaders with another seed, and with the same seed and the
//     enemy's AI flags at 0;
// (3) the Elite Four and the Champion, every party the hack has for them, once: every battle ends.
// Knobs: BOSS_ARENA_ROUNDS (default 5), BOSS_ARENA_JOBS (emulators at once, default 2).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-boss-arena
import { readFileSync } from 'node:fs';
import { arena, row, ENGINE } from '../arena.mjs';
import { REC, dataFile } from '../lib/addr.mjs';
import { fixLua } from './toxic-debris-soft-lock.mjs';

export const title = "Radical Red's bosses in the bench arena: every battle ends, five rounds are the same, and a changed seed or AI is seen";
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const ROUNDS = Number(process.env.BOSS_ARENA_ROUNDS ?? 5), JOBS = Number(process.env.BOSS_ARENA_JOBS ?? 2);
const SEED = 2712, OTHER = 2713;

// the trainers of a category (lua/data/rr41/trainer_cats.lua, generated from the image)
const CATS = readFileSync(dataFile('trainer_cats.lua'), 'utf8');
const ofCat = (cat) => [...CATS.matchAll(/^ {4}\[(\d+)\] = "(\w+)"/gm)].filter((m) => m[2] === cat).map((m) => Number(m[1]));

export default async function (t, states) {
  const leaders = ofCat('leader'), league = ofCat('elite');
  t.check('the leaders and the League are in the data', leaders.length === 8 && league.length >= 5, `leaders ${leaders.join(' ')}; League ${league.join(' ')}`);
  const run = (name, ids, seed, flags = 'original') => () => {
    let i = 0;
    return arena({ state: states.littleroot, engine: ENGINE, mode: 'singles', n: ids.length, seed, pick: () => ids[i++], maxFrames: 120000,
      enemy: { flags }, player: { flags: 'original' }, lua: fixLua(), name: `boss-arena-${name}` });
  };
  const arms = [...Array.from({ length: ROUNDS }, (_, k) => [`round ${k + 1}`, run(`r${k + 1}`, leaders, SEED)]),
    ['another seed', run('seed', leaders, OTHER)], ['enemy flags 0', run('flags0', leaders, SEED, 0)], ['League', run('league', league, SEED)]];
  const out = {};
  let next = 0;
  await Promise.all(Array.from({ length: JOBS }, async () => {
    while (next < arms.length) { const [name, go] = arms[next++]; out[name] = await go(); console.log(`    ${name}: ${row(out[name])}`); }
  }));

  const line = (r) => r.results.map((x) => `${x.trainer}:${x.res}:${x.turns}:${x.frames}`).join(' ');
  const stuck = (r) => r.results.filter((x) => !['won', 'lost', 'drew'].includes(x.res)).map((x) => `trainer ${x.trainer}: ${x.res} ${x.notes}`);
  const rounds = arms.slice(0, ROUNDS).map(([name]) => out[name]);
  const bad = rounds.flatMap(stuck);
  t.check(`(1) the eight leaders with their whole party: every battle of the ${ROUNDS} rounds ends`, rounds.every((r) => r.n === leaders.length) && !bad.length,
    bad.length ? bad.join('; ') : line(rounds[0]));
  const differ = rounds.map((r, k) => (line(r) === line(rounds[0]) ? null : `round ${k + 1}: ${line(r)}`)).filter(Boolean);
  t.check(`(1) the ${ROUNDS} rounds are the same battle by battle (outcome, turns, frames)`, !differ.length, differ.length ? `round 1: ${line(rounds[0])}; ${differ.join('; ')}` : `${ROUNDS} times the same`);
  for (const name of ['another seed', 'enemy flags 0']) t.check(`(2) control, ${name}: the battles are others`, line(out[name]) !== line(rounds[0]), line(out[name]));
  const left = stuck(out.League);
  t.check(`(3) the Elite Four and the Champion, ${league.length} parties: every battle ends`, out.League.n === league.length && !left.length, left.length ? left.join('; ') : line(out.League));
}
