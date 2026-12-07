// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-themed-leaders: the randomizer's themed leaders and held items in both games, on Route 102 before the
// first Pokémon. rnd_leaders = type: every gym leader, Elite Four member (and the Champion where no rival starter line is in his party)
// keeps one type for the whole party, the same for every id of one person (lua/data/trainer_cats.lua `person`). rnd_held = on: the held
// item of every trainer Pokémon that carries one is drawn from the held-item pool (an item with a hold effect, no key item).
// (1) the defaults: the same parties in both games, 12 leader / Elite Four people, some Pokémon hold items; (2) rnd_leaders
// alone: the same parties in both games, every leader / Elite Four party shares one type, a person's ids share it, no other trainer moves;
// (3) rnd_leaders with rnd_trainers total, similar and rnd_types total: the themes hold under the types in force, and the other trainers
// are exactly what rnd_trainers draws without leaders (their draws did not move); (4) rnd_held alone: the same items in both games, every
// held item has a hold effect and is no key item, most changed, the ground items stay; (5) rnd_items hidden with and without rnd_held:
// the ground items are the same shuffle, the held ones not touched by it; (6) everything off: the originals.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer themed leaders and held items: one type per leader party in both games, held items from the pool';
export const unlocked = true;

const SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

// One game: { mon: [[trainer, species]...] in the plan's order, types: [[t1, t2]...] by species, person: { trainer: "leader:1" }, held: [[value, effect,
// pocket]...] (group 3 of the item list), ground: [value...] (groups 1 and 2) }
const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local syms = require("data.symbols")
  local addrs, grp = rnd.trainer_addrs(m)
  local mon = {}
  for i, a in ipairs(addrs) do mon[#mon + 1] = "[" .. grp[i] .. "," .. (m.read8(a) | m.read8(a + 1) << 8) .. "]" end
  local ta = rnd.types_addrs()
  local types = {}
  for s = 0, #ta // 2 - 1 do types[#types + 1] = "[" .. m.read8(ta[s * 2 + 1]) .. "," .. m.read8(ta[s * 2 + 2]) .. "]" end
  local cats = package.loaded["data.trainer_cats"]; local ok = type(cats) == "table"
  local person = {}
  if ok and cats.person then
    local ids = {}
    for id in pairs(cats.person) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do person[#person + 1] = '"' .. id .. '":"' .. cats.person[id] .. '"' end
  end
  local ia, ig = rnd.item_addrs(m)
  local held, ground = {}, {}
  for i, a in ipairs(ia) do
    local v = m.read8(a) | m.read8(a + 1) << 8
    if ig[i] == 3 then
      held[#held + 1] = "[" .. v .. "," .. m.read8(syms.addr.gItems + v * 44 + rnd.HOLD_AT) .. "," .. m.read8(syms.addr.gItems + v * 44 + 26) .. "]"
    else
      ground[#ground + 1] = v
    end
  end
  return '{"keyPocket":' .. syms.const.POCKET_KEY_ITEMS .. ',"mon":[' .. table.concat(mon, ",") .. '],"types":[' .. table.concat(types, ",") .. '],"person":{' .. table.concat(person, ",")
    .. '},"held":[' .. table.concat(held, ",") .. '],"ground":[' .. table.concat(ground, ",") .. ']}'`));

const monsOf = (snap) => snap.mon.map((x) => x.join(':')).join(',');
const heldOf = (snap) => snap.held.map((x) => x[0]).join(',');
const groundOf = (snap) => snap.ground.join(',');
// the parties of one trainer: its species (the plan walks each party once, under the first trainer that uses it)
const party = (snap, id) => snap.mon.filter((x) => x[0] === Number(id)).map((x) => x[1]);
const sharesType = (snap, species) => species.length > 0 && [0, 1].some((k) => species.every((s) => snap.types[species[0]][k] === snap.types[s][0] || snap.types[species[0]][k] === snap.types[s][1]));
function people(snap) {
  const out = new Map();
  for (const [id, who] of Object.entries(snap.person)) {
    if (!party(snap, id).length) continue;
    if (!out.has(who)) out.set(who, []);
    out.get(who).push(id);
  }
  return out;
}
// the people whose parties (all their ids together) share one type, and how many people there are of that kind
function themeMisses(snap, kinds) {
  let bad = 0, total = 0;
  const list = [];
  for (const [who, ids] of people(snap)) {
    if (!kinds.some((k) => who.startsWith(k))) continue;
    total++;
    if (!sharesType(snap, ids.flatMap((id) => party(snap, id)))) { bad++; list.push(who); }
  }
  return { bad, total, list };
}
// the trainers that are not in `person`, as "trainer:species" pairs
const others = (snap) => snap.mon.filter((x) => !(String(x[0]) in snap.person)).map((x) => x.join(':')).join(',');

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

    // (1) the defaults
    const def = await both();
    const vanilla = themeMisses(def[0], ['leader', 'elite']);
    t.check('(1) defaults: the same parties and held items in both games; there are 8 leaders and 4 Elite Four members with a party; some Pokémon hold items',
      monsOf(def[0]) === monsOf(def[1]) && heldOf(def[0]) === heldOf(def[1]) && vanilla.total === 12 && def[0].held.length > 0,
      `people ${vanilla.total} (the vanilla leaders are themed already: ${vanilla.total - vanilla.bad} keep one type); held-item slots ${def[0].held.length}, ground ${def[0].ground.length}`);

    // (2) rnd_leaders alone
    await rule(d, 'rnd_seed', SEED);
    const lead = await set({ rnd_leaders: 'type' });
    const m2 = [themeMisses(lead[0], ['leader', 'elite']), themeMisses(lead[1], ['leader', 'elite'])];
    const champ = themeMisses(lead[0], ['champion']);
    t.check('(2) rnd_leaders: the same parties in both games; every leader and Elite Four member keeps one type across all their ids; the parties differ from the originals',
      monsOf(lead[0]) === monsOf(lead[1]) && m2[0].bad === 0 && m2[1].bad === 0 && m2[0].total === 12 && monsOf(lead[0]) !== monsOf(def[0]),
      `people ${m2[0].total}, without one type: ${m2[0].bad} ${m2[0].list}; champion ids with one type: ${champ.total - champ.bad} of ${champ.total}`);
    t.check('(2) every other trainer keeps the original party', others(lead[0]) === others(def[0]) && others(lead[1]) === others(def[0]));
    t.check('(2) the held items and the ground items are untouched', heldOf(lead[0]) === heldOf(def[0]) && groundOf(lead[0]) === groundOf(def[0]));

    // (3) with rnd_trainers and rnd_types
    const rows = [];
    for (const [trainers, types] of [['total', 'off'], ['similar', 'off'], ['total', 'total']]) {
      await rule(d, 'rnd_leaders', 'off');
      await rule(d, 'rnd_trainers', trainers);
      await rule(d, 'rnd_types', types);
      await d.step(40);
      const base = await both();
      await rule(d, 'rnd_leaders', 'type');
      await d.step(40);
      const on = await both();
      const mm = themeMisses(on[0], ['leader', 'elite']);
      const free = themeMisses(base[0], ['leader', 'elite']);
      rows.push({ trainers, types, ok: monsOf(on[0]) === monsOf(on[1]) && mm.bad === 0 && mm.total === 12 && others(on[0]) === others(base[0]) && others(on[1]) === others(base[1]),
        free: free.bad });
    }
    t.check('(3) rnd_leaders with rnd_trainers total / similar and rnd_types total: the same parties in both games, every leader and Elite Four party keeps one type under the types in force, and the other trainers are the draw without leaders (the plain draw does not keep one type)',
      rows.every((r) => r.ok && r.free > 0), rows.map((r) => `${r.trainers}/${r.types}: ${r.ok ? 'ok' : 'FAIL'}, plain draw without one type ${r.free}`).join('; '));
    await rule(d, 'rnd_leaders', 'off');
    await rule(d, 'rnd_trainers', 'off');
    await rule(d, 'rnd_types', 'off');

    // (4) rnd_held alone
    const held = await set({ rnd_held: 'on' });
    const inPool = (snap) => snap.held.every((x) => x[1] !== 0 && x[2] !== snap.keyPocket);
    const changed = held[0].held.filter((x, i) => x[0] !== def[0].held[i][0]).length;
    t.check('(4) rnd_held: the same held items in both games; every one has a hold effect and is no key item; most changed; the parties and the ground items stay',
      heldOf(held[0]) === heldOf(held[1]) && inPool(held[0]) && inPool(held[1]) && changed > def[0].held.length / 2 && held[0].held.length === def[0].held.length
        && monsOf(held[0]) === monsOf(def[0]) && groundOf(held[0]) === groundOf(def[0]),
      `held-item slots ${held[0].held.length}, changed ${changed}`);
    t.check('(4) the originals were not all in the pool\'s sort of item (the test is not empty): some default slot held no hold-effect item or the draw differs',
      heldOf(held[0]) !== heldOf(def[0]));

    // (5) the ground shuffle with and without held items
    const ground = await set({ rnd_held: 'off', rnd_items: 'hidden' });
    const both5 = await set({ rnd_held: 'on' });
    t.check('(5) rnd_items hidden: the ground items are shuffled (a permutation) and the held ones not; with rnd_held too the ground shuffle is the same and the held items are drawn',
      groundOf(ground[0]) === groundOf(ground[1]) && groundOf(ground[0]) !== groundOf(def[0])
        && [...ground[0].ground].sort((a, b) => a - b).join() === [...def[0].ground].sort((a, b) => a - b).join()
        && heldOf(ground[0]) === heldOf(def[0]) && groundOf(both5[0]) === groundOf(ground[0]) && heldOf(both5[0]) === heldOf(held[0])
        && heldOf(both5[0]) === heldOf(both5[1]),
      `ground ${def[0].ground.length}`);

    // (6) everything off
    await set({ rnd_held: 'off', rnd_items: 'off' });
    const back = await both();
    t.check('(6) every option off: the originals in both games', monsOf(back[0]) === monsOf(def[0]) && monsOf(back[1]) === monsOf(def[0]) && heldOf(back[0]) === heldOf(def[0])
      && heldOf(back[1]) === heldOf(def[0]) && groundOf(back[0]) === groundOf(def[0]) && groundOf(back[1]) === groundOf(def[0]));
  } finally {
    await d.close();
  }
}
