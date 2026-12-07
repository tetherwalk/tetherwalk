// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-wild-variants: the wild variants of the randomizer in both games, on Route 102 before the first
// Pokémon. rnd_wild = total with rnd_wild_style zone_type (one type per zone), global (a 1:1 map) or all (every species at least once),
// and rnd_legend (a legendary only in place of a legendary). The vanilla wild tables hold no legendary, so two are invented first (Mewtwo
// in the first table's first slot, Articuno in the last table's, written into each game's in-memory ROM before any rule is chosen).
// (1) the plain draw as the reference; (2) zone_type: both games hold the same tables, and the tables of one zone share a type;
// (3) global: the same tables, the same species is the same new one in every table and no two species become one; (4) all: the same
// tables and the species the tables hold are exactly the pool (the coverage count equals the pool); (5) rnd_legend with each variant and
// with scaled: the same tables, the invented legendaries become legendaries and nothing else does; (6) everything off: the originals.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, snapshot, setStarted } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer wild variants: one type per zone, a 1:1 global map, every species at least once, legendaries only by legendaries';
export const unlocked = true;

const SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860, MEWTWO = 150, ARTICUNO = 144;

const species = (snap) => snap.slots.map((x) => x.s).join(',');

// invents a legendary in the first slot of the first table and of the last table (the originals of everything that follows)
const invent = (e) => e.lua(`local rnd = require("lib.randomizer"); local env = coop.client.env; local base = require("lib.rom").START
  local addrs, grp = rnd.wild_addrs(env.mem)
  local last = 1
  for i = 2, #addrs do if grp[i] ~= grp[i - 1] then last = i end end
  local native = 0 -- the legendaries the game's own tables hold (none on vanilla; Radical Red has some), the overwritten slots aside
  for i, a in ipairs(addrs) do if i ~= 1 and i ~= last and rnd.LEGEND[env.mem.read16(a)] and env.mem.read16(a) ~= 303 then native = native + 1 end end
  for _, w in ipairs({ { 1, ${MEWTWO} }, { last, ${ARTICUNO} } }) do
    local a = addrs[w[1]] - base
    env.rom_write8(a, w[2] & 0xFF); env.rom_write8(a + 1, w[2] >> 8)
  end
  return tostring(native)`);

// the zones with a type every species of the zone shares (the number of zones that do not)
function zoneMisses(snap) {
  const zones = new Map();
  for (const x of snap.slots) {
    if (!zones.has(x.z)) zones.set(x.z, []);
    zones.get(x.z).push(x.s);
  }
  let bad = 0;
  for (const list of zones.values()) {
    const common = [...new Set(snap.types[list[0]])].filter((ty) => list.every((s) => snap.types[s].includes(ty)));
    if (common.length === 0) bad++;
  }
  return { bad, zones: zones.size };
}
// the same species is the same new one everywhere, and no two species become one: [conflicts, collisions]
function globalMisses(def, on) {
  const map = new Map(), back = new Map();
  let conflicts = 0, collisions = 0;
  def.slots.forEach((x, i) => {
    const n = on.slots[i].s;
    if (map.has(x.s) && map.get(x.s) !== n) conflicts++;
    map.set(x.s, n);
    if (back.has(n) && back.get(n) !== x.s) collisions++;
    back.set(n, x.s);
  });
  return [conflicts, collisions];
}
// a legendary original became a legendary and no other did: the number of slots that broke it
function legendMisses(def, on) {
  const legend = new Set(on.legend.filter((s) => s !== 303));
  return def.slots.filter((x, i) => legend.has(x.s) !== legend.has(on.slots[i].s)).length;
}

export default async function (t, states) {
  t.note('invented setup: Mewtwo and Articuno written into two wild slots of each game\'s in-memory ROM before any rule (no vanilla wild table holds a legendary); FLAG_SYS_POKEMON_GET cleared by hand when the state has it');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    let native = 0;
    await d.connect();
    for (const e of [d.A, d.B]) {
      if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') { t.note('the state has the game started: FLAG_SYS_POKEMON_GET cleared by hand'); await setStarted(e, 0); }
      native = Number(await invent(e));
    }
    if (native) t.note(`the game's own wild tables hold ${native} legendary slots besides the two invented ones`);
    await d.step(40);
    const def = [await snapshot(d.A), await snapshot(d.B)];
    const legendIds = new Set(def[0].legend.filter((s) => s !== 303));
    t.check('(1) the invented legendaries are in both games\' originals and nowhere else (but the game\'s own)',
      species(def[0]) === species(def[1]) && def[0].slots.filter((x) => legendIds.has(x.s)).length === 2 + native, `${def[0].slots.filter((x) => legendIds.has(x.s)).length} legendary slots`);

    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_wild', 'total');
    await d.step(40);
    const plain = [await snapshot(d.A), await snapshot(d.B)];
    const set = async (style, legend, wild = 'total') => {
      await rule(d, 'rnd_wild', wild);
      await rule(d, 'rnd_wild_style', style);
      await rule(d, 'rnd_legend', legend);
      await d.step(40);
      return [await snapshot(d.A), await snapshot(d.B)];
    };
    const plainZ = zoneMisses(plain[0]);

    // (2) zone_type
    const z = await set('zone_type', 'off');
    const zm = zoneMisses(z[0]);
    t.check('(2) zone_type: the same tables in both games, different from the plain draw; the tables of every zone share a type (the plain draw does not)',
      species(z[0]) === species(z[1]) && species(z[0]) !== species(plain[0]) && zm.bad === 0 && zm.zones > 50 && plainZ.bad > zm.zones / 4,
      `zones ${zm.zones}, without a shared type: ${zm.bad} (plain draw: ${plainZ.bad})`);

    // (3) global
    const g = await set('global', 'off');
    const gm = globalMisses(def[0], g[0]);
    const gp = globalMisses(def[0], plain[0]);
    t.check('(3) global: the same tables in both games; one species is the same new one in every table and no two become one (the plain draw breaks both)',
      species(g[0]) === species(g[1]) && gm[0] === 0 && gm[1] === 0 && gp[0] > 0, `global: ${gm}; plain: ${gp}`);

    // (4) all
    const a = await set('all', 'off');
    const seen = new Set(a[0].slots.map((x) => x.s)), pool = new Set(a[0].pool);
    const plainSeen = new Set(plain[0].slots.map((x) => x.s));
    t.check('(4) all: the same tables in both games; the species the tables hold are exactly the pool (coverage count equals the pool); the plain draw leaves some out',
      species(a[0]) === species(a[1]) && seen.size === pool.size && [...seen].every((s) => pool.has(s)) && plainSeen.size < pool.size,
      `distinct ${seen.size}, pool ${pool.size}, plain ${plainSeen.size}`);

    // (5) rnd_legend
    const rows = [];
    for (const [style, wild] of [['off', 'total'], ['zone_type', 'total'], ['global', 'total'], ['all', 'total'], ['off', 'scaled'], ['global', 'similar']]) {
      const l = await set(style, 'on', wild);
      rows.push({ style, wild, ok: species(l[0]) === species(l[1]), miss: legendMisses(def[0], l[0]), n: l[0].slots.filter((x) => legendIds.has(x.s)).length });
    }
    const noLegend = legendMisses(def[0], plain[0]);
    t.check('(5) rnd_legend on (total, each style, scaled, similar): the same tables in both games; the invented legendaries become legendaries and nothing else does (off: they become common species)',
      rows.every((r) => r.ok && r.miss === 0 && r.n >= 2) && noLegend > 0, rows.map((r) => `${r.wild}/${r.style}: miss ${r.miss}, legendary slots ${r.n}`).join('; ') + `; off: ${noLegend}`);

    // (6) everything off: the originals
    await rule(d, 'rnd_wild_style', 'off');
    await rule(d, 'rnd_legend', 'off');
    await rule(d, 'rnd_wild', 'off');
    await d.step(40);
    const back = [await snapshot(d.A), await snapshot(d.B)];
    t.check('(6) every option off: the originals (the invented legendaries included) in both games', species(back[0]) === species(def[0]) && species(back[1]) === species(def[0]));
  } finally {
    await d.close();
  }
}
