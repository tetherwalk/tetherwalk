// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-scaled-wild: the randomizer's "scaled" wild Pokémon in both games, on Route 102 before the first
// Pokémon. rnd_wild = scaled: each wild table draws only species whose base stat total fits the level band of that table (lib/randomizer.lua
// wild_top / wild_floor), so the pool grows along the game.
// (1) the defaults: the wild tables as the ROM has them; (2) a seed of the players' own and rnd_wild = scaled: both games hold the very same
// tables (byte for byte), different from the originals, the levels untouched; every slot's species has a base stat total inside the band of
// its table; the earliest table's strongest species is under the latest table's weakest, and the pool grows with the level; (3) the same
// seed again after the rule was off and on: the same tables from the kept originals; (4) another seed: other tables, still in their bands.
// Invented memory setup (not in the game): FLAG_SYS_POKEMON_GET cleared by hand when the state already has it.
import { readFileSync, existsSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { K, REC, dataFile } from '../lib/addr.mjs';

export const title = 'randomizer scaled wild: the same tables in both games, every species inside its table\'s level band, the pool grows with the level';
export const unlocked = true;

const SEED = 123, OTHER = 321, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

const TW = REC.dir && existsSync(dataFile('tweaks.lua')) ? readFileSync(dataFile('tweaks.lua'), 'utf8') : '';
const RND = TW.match(/^ {2}rnd = \{[^]*?^ {2}\},$/m)?.[0] ?? '';
export const OURS = /^ {4}ours = true,/m.test(RND);
export const CFRU = /^ {4}cfru = \{/m.test(RND);
const ABSENT = Object.fromEntries([...(RND.match(/ {4}absent = \{\n((?: +rnd_\w+ = ".*",\n)*)/)?.[1] ?? '').matchAll(/(rnd_\w+) = "(.*)",/g)].map((m) => [m[1], m[2]]));
export const absent = (k) => ABSENT[k];
export function absentWhy(keys) {
  const k = keys.find((x) => ABSENT[x]);
  return k ? `${REC.id} has no ${k} (its tables cannot carry it: ${ABSENT[k]})` : undefined;
}

export async function rule(d, k, v) {
  if (OURS && !d.oursOn && k !== 'rnd_ours') { d.oursOn = true; await rule(d, 'rnd_ours', 'on'); }
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${lit})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// One game's wild tables: { slots: [{ g: the table, zone, hi: its highest original level, lo, top, floor: its band, s: species }...],
// bst: the base stat total of every species, pool: the species a draw may give, legend: the legendary ids, types: [type1, type2] of every species }.
// Walks the very tables of lib/randomizer.lua (wild_addrs); the level bytes sit just before each species.
export const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local addrs, grp = rnd.wild_addrs(m)
  local zone = rnd.wild_zone(m)
  local top = {}
  for i, a in ipairs(addrs) do top[grp[i]] = math.max(top[grp[i]] or 0, m.read8(a - 1)) end
  local slots = {}
  for i, a in ipairs(addrs) do
    local h = top[grp[i]]
    -- An empty slot (species 0, Radical Red's placeholder tables) is never drawn and left out of the checks
    if m.read16(a) ~= 0 then slots[#slots + 1] = string.format('{"g":%d,"z":%d,"hi":%d,"top":%d,"floor":%d,"s":%d}', grp[i], zone[grp[i]] or 0, h, rnd.wild_top(h), rnd.wild_floor(h), m.read8(a) | m.read8(a + 1) << 8) end
  end
  local st = rnd.stats_addrs()
  local bst, types = {}, {}
  local ta = rnd.types_addrs()
  for s = 0, #st // 6 - 1 do
    local t = 0
    for j = 1, 6 do t = t + m.read8(st[s * 6 + j]) end
    bst[#bst + 1] = t
    types[#types + 1] = "[" .. m.read8(ta[s * 2 + 1]) .. "," .. m.read8(ta[s * 2 + 2]) .. "]"
  end
  local legend = {}
  for s in pairs(rnd.LEGEND) do legend[#legend + 1] = s end
  table.sort(legend)
  return '{"slots":[' .. table.concat(slots, ",") .. '],"bst":[' .. table.concat(bst, ",") .. '],"types":[' .. table.concat(types, ",")
    .. '],"pool":[' .. table.concat(rnd.POOL, ",") .. '],"legend":[' .. table.concat(legend, ",") .. ']}'`));

export const setStarted = (e, on) => e.lua(`coop.client.save:write_flag(${POKEMON_GET}, ${on}); return "ok"`);

const species = (snap) => snap.slots.map((x) => x.s).join(',');
const levels = (snap) => snap.slots.map((x) => x.hi).join(',');
// the tables (by address) as { hi, species: [...] }
function tables(snap) {
  const out = new Map();
  for (const x of snap.slots) {
    if (!out.has(x.g)) out.set(x.g, { hi: x.hi, top: x.top, floor: x.floor, species: [] });
    out.get(x.g).species.push(x.s);
  }
  return [...out.values()];
}
// every slot of the plan against its table's band: the number outside it
const outside = (snap) => snap.slots.filter((x) => snap.bst[x.s] > x.top || snap.bst[x.s] < x.floor).length;

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand when the state already has it; no Pokémon needed (the rules are chosen before the start)');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') { t.note('the state has the game started: FLAG_SYS_POKEMON_GET cleared by hand'); await setStarted(e, 0); }
    }
    await d.step(40);

    // (1) the defaults
    const def = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(1) defaults: the wild tables are the same in both games and there are tables to scale (at least 100 slots, levels above 0)',
      species(def[0]) === species(def[1]) && def[0].slots.length >= 100 && def[0].slots.some((x) => x.hi > 0), `${def[0].slots.length} slots`);

    // (2) scaled
    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_wild', 'scaled');
    await d.step(40);
    const on = [await snapshot(d.A), await snapshot(d.B)];
    const gA = tables(on[0]);
    const changed = on[0].slots.filter((x, i) => x.s !== def[0].slots[i].s).length;
    t.check('(2) scaled: both games hold the same wild tables, byte for byte; they differ from the originals (most slots) and the levels are untouched',
      species(on[0]) === species(on[1]) && changed > def[0].slots.length / 2 && levels(on[0]) === levels(def[0]) && levels(on[1]) === levels(def[0]),
      `slots ${on[0].slots.length}, changed ${changed}`);
    const out = [outside(on[0]), outside(on[1])];
    t.check('(2) every slot\'s species has a base stat total inside the band of its table (floor 55 % of the ceiling, ceiling 240 + 8 x the highest level)',
      out[0] === 0 && out[1] === 0 && on[0].slots.every((x) => on[0].pool.includes(x.s)), `outside ${out}`);
    // the earliest and the latest table
    const early = gA.reduce((a, b) => (b.hi < a.hi ? b : a)), late = gA.reduce((a, b) => (b.hi > a.hi ? b : a));
    const maxB = (g) => Math.max(...g.species.map((s) => on[0].bst[s])), minB = (g) => Math.min(...g.species.map((s) => on[0].bst[s]));
    t.check('(2) the early table\'s strongest species stays under its ceiling, which is under the latest table\'s weakest: the pool grows along the game',
      maxB(early) <= early.top && early.top < minB(late), `early: level ${early.hi}, max BST ${maxB(early)}, ceiling ${early.top}; late: level ${late.hi}, min BST ${minB(late)}, floor ${late.floor}`);
    const mean = (gs) => gs.reduce((s, g) => s + g.species.reduce((a, x) => a + on[0].bst[x], 0), 0) / gs.reduce((s, g) => s + g.species.length, 0);
    const lowG = gA.filter((g) => g.hi <= 12), highG = gA.filter((g) => g.hi >= 35);
    t.check('(2) the tables of level 12 or less average a lower base stat total than those of level 35 or more',
      lowG.length > 0 && highG.length > 0 && mean(lowG) + 100 < mean(highG), `low ${mean(lowG).toFixed(0)} (${lowG.length} tables), high ${mean(highG).toFixed(0)} (${highG.length} tables)`);

    // (3) off and on again: the same tables from the kept originals
    await rule(d, 'rnd_wild', 'off');
    await d.step(40);
    const back = [await snapshot(d.A), await snapshot(d.B)];
    await rule(d, 'rnd_wild', 'scaled');
    await d.step(40);
    const again = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(3) off: the originals come back in both games; scaled again: the same tables as before',
      species(back[0]) === species(def[0]) && species(back[1]) === species(def[0]) && species(again[0]) === species(on[0]) && species(again[1]) === species(on[0]),
      `back ${species(back[0]) === species(def[0])}, again ${species(again[0]) === species(on[0])}`);

    // (4) another seed
    await rule(d, 'rnd_seed', OTHER);
    await d.step(40);
    const other = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(4) another seed: other tables, the same in both games, every species still inside its band',
      species(other[0]) === species(other[1]) && species(other[0]) !== species(on[0]) && outside(other[0]) === 0 && outside(other[1]) === 0,
      `outside ${outside(other[0])}`);
  } finally {
    await d.close();
  }
}
