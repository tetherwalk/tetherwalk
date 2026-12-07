// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-evolutions: the randomizer's evolution variants in both games, on Route 102 before the first
// Pokémon. They refine rnd_evos = random: rnd_evo_type = on (a Pokémon evolves into one that shares a type with it), rnd_evo_stages = on
// (the new form has as many stages after it as the original target had, so a line keeps its length), rnd_evo_change = on (an evolution
// never leads to what it did, nor back to the Pokémon itself). Nincada's evolutions (Ninjask and the Shedinja it leaves) and Shedinja as a
// target are never touched. (1) the defaults and the plain rnd_evos draw as the reference (it breaks all three rules); (2) one variant at a
// time: the same targets in both games and the rule holds for every evolution; (3) the three together; (4) another seed: change still holds
// and the targets are another draw; (5) the variants alone plan nothing; (6) everything off: the originals.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, CFRU } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer evolution variants: same type, same number of stages, always change, in both games';
export const unlocked = true;

const SEED = 123, SEED2 = 77, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860, NINCADA = 301, SHEDINJA = 303;

// One game: { evo: [[evolving species, target]...] in the plan's order, types: [[t1, t2]...] by species }
const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local addrs, grp = rnd.evo_addrs(m, {})
  local evo = {}
  for i, a in ipairs(addrs) do evo[#evo + 1] = "[" .. grp[i] .. "," .. (m.read8(a) | m.read8(a + 1) << 8) .. "]" end
  local ta = rnd.types_addrs()
  local types = {}
  for s = 0, #ta // 2 - 1 do types[#types + 1] = "[" .. m.read8(ta[s * 2 + 1]) .. "," .. m.read8(ta[s * 2 + 2]) .. "]" end
  return '{"evo":[' .. table.concat(evo, ",") .. '],"types":[' .. table.concat(types, ",") .. ']}'`));

const targets = (snap) => snap.evo.map((x) => x.join(':')).join(',');
const shares = (snap, a, b) => snap.types[a].some((x) => snap.types[b].includes(x));

// the number of stages after a species in the original table (a species without an evolution: 0)
function depthOf(def) {
  const next = new Map();
  for (const [from, to] of def.evo) { if (!next.has(from)) next.set(from, []); next.get(from).push(to); }
  const memo = new Map();
  const depth = (s, seen = new Set()) => {
    if (memo.has(s)) return memo.get(s);
    if (seen.has(s) || !next.has(s)) return 0;
    seen.add(s);
    const v = 1 + Math.max(...next.get(s).map((x) => depth(x, seen)));
    memo.set(s, v);
    return v;
  };
  return depth;
}

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand when the state has it; no Pokémon needed (the rules are chosen before the start)');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') { t.note('the state has the game started: FLAG_SYS_POKEMON_GET cleared by hand'); await setStarted(e, 0); }
    }
    await d.step(40);
    const both = async () => [await snapshot(d.A), await snapshot(d.B)];
    const set = async (rules) => {
      for (const [k, v] of Object.entries(rules)) await rule(d, k, v);
      await d.step(40);
      return both();
    };
    const off = { rnd_evos: 'off', rnd_evo_type: 'off', rnd_evo_stages: 'off', rnd_evo_change: 'off' };

    // (1) the defaults and the plain draw
    const def = await both();
    const depth = depthOf(def[0]);
    // per evolution (not Nincada's): [shares a type, same number of stages as the original target, changed]
    const rows = (snap) => snap.evo.map(([from, to], i) => ({ from, to, orig: def[0].evo[i][1], ok: [shares(snap, from, to), depth(to) === depth(def[0].evo[i][1]), to !== def[0].evo[i][1] && to !== from] }))
      .filter((x) => x.from !== NINCADA);
    const broken = (snap, k) => rows(snap).filter((x) => !x.ok[k]).length;
    const nincadaKept = (snap) => snap.evo.every(([from, to], i) => from !== NINCADA || to === def[0].evo[i][1]);
    const noShedinja = (snap) => snap.evo.every(([from, to]) => from === NINCADA || to !== SHEDINJA);
    await rule(d, 'rnd_seed', SEED);
    const plain = await set({ ...off, rnd_evos: 'random' });
    t.check('(1) defaults: the same table in both games; rnd_evos = random alone breaks all three rules (types, stages, change) in some evolutions and keeps Nincada\'s and Shedinja out',
      targets(def[0]) === targets(def[1]) && targets(plain[0]) === targets(plain[1]) && targets(plain[0]) !== targets(def[0])
        && broken(plain[0], 0) > 10 && broken(plain[0], 1) > 10 && (broken(plain[0], 2) > 0 || CFRU) && nincadaKept(plain[0]) && noShedinja(plain[0]),
      `evolutions ${rows(def[0]).length}; plain draw breaks types ${broken(plain[0], 0)}, stages ${broken(plain[0], 1)}, change ${broken(plain[0], 2)}`);

    // (2) one variant at a time
    for (const [key, k, what] of [['rnd_evo_type', 0, 'every target shares a type with what evolves'], ['rnd_evo_stages', 1, 'every target has as many stages after it as the original target'],
      ['rnd_evo_change', 2, 'no evolution leads to its original target or to the Pokémon itself']]) {
      const one = await set({ ...off, rnd_evos: 'random', [key]: 'on' });
      t.check(`(2) ${key}: the same table in both games; ${what}; Nincada and Shedinja untouched; not the plain draw`,
        targets(one[0]) === targets(one[1]) && broken(one[0], k) === 0 && broken(one[1], k) === 0 && nincadaKept(one[0]) && noShedinja(one[0]) && targets(one[0]) !== targets(plain[0]),
        `evolutions ${rows(one[0]).length}, broken ${broken(one[0], k)}`);
    }

    // (3) the three together
    const all = await set({ ...off, rnd_evos: 'random', rnd_evo_type: 'on', rnd_evo_stages: 'on', rnd_evo_change: 'on' });
    t.check('(3) the three together: the same table in both games, stages and change hold for every evolution, the type for all but the few with no candidate of that type',
      targets(all[0]) === targets(all[1]) && broken(all[0], 1) === 0 && broken(all[0], 2) === 0 && broken(all[0], 0) <= 3 && nincadaKept(all[0]) && noShedinja(all[0]),
      `type breaks ${broken(all[0], 0)} of ${rows(all[0]).length}`);

    // (4) another seed
    await rule(d, 'rnd_seed', SEED2);
    await d.step(40);
    const all2 = await both();
    t.check('(4) another seed: the same table in both games, another draw, change and stages still hold',
      targets(all2[0]) === targets(all2[1]) && targets(all2[0]) !== targets(all[0]) && broken(all2[0], 1) === 0 && broken(all2[0], 2) === 0 && nincadaKept(all2[0]) && noShedinja(all2[0]));
    await rule(d, 'rnd_seed', SEED);

    // (5) the variants alone plan nothing
    const alone = await set({ ...off, rnd_evo_type: 'on', rnd_evo_stages: 'on', rnd_evo_change: 'on' });
    t.check('(5) the variants without rnd_evos: the originals in both games', targets(alone[0]) === targets(def[0]) && targets(alone[1]) === targets(def[0]));

    // (6) everything off
    const back = await set(off);
    t.check('(6) every option off: the originals in both games', targets(back[0]) === targets(def[0]) && targets(back[1]) === targets(def[0]));
  } finally {
    await d.close();
  }
}
