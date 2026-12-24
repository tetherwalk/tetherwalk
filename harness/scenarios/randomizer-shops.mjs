// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-shops: the randomizer's Poké Marts (rnd_shops) in both games, on Route 102 before the first
// Pokémon. Each mart's clerk runs `pokemart list`; the routed ROM's lua/data/<rom>/statics.lua names every pokemart command, and
// lib/randomizer.lua draws every list from the shop pool (stream 312).
// (1) the defaults: the same lists in both games; (2) on: the same new lists in both games, each as long as before, never a key item,
// an HM or an item that costs nothing, no item twice in a mart, the Poké Balls and the evolution stones where they were, most items
// changed; (3) the game's own
// mart, opened on a changed list, sells the drawn item: A and B each buy its first item; (4) another seed: other lists, the same in
// both; (5) off: the originals in both games.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as SYM, bagCount, inOverworld } from '../lib/game.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer shops: the same mart lists in both games, key items never sold, the mart sells the drawn item';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_shops']);

const SEED = 123, SEED2 = 77, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

// One game's marts: [{ a: address, g: mart, it: item, key: in the key-item pocket, hm, price }]
const marts = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local C, A = require("data.symbols").const, require("data.symbols").addr
  local key, bytes, pocket, hm = C.POCKET_KEY_ITEMS, C.ITEM_BYTES or 44, C.ITEM_POCKET_AT or 26, C.ITEM_HM01 or 339
  local addrs, grp = rnd.shop_addrs(m)
  local o = {}
  for i, a in ipairs(addrs) do
    local it = m.read8(a) | m.read8(a + 1) << 8
    local row = A.gItems + it * bytes
    o[#o + 1] = string.format('{"a":%d,"g":%d,"it":%d,"key":%s,"hm":%s,"price":%d}', a, grp[i], it, tostring(m.read8(row + pocket) == key),
      tostring(it >= hm and it <= hm + 7), m.read8(row + 16) | m.read8(row + 17) << 8)
  end
  return "[" .. table.concat(o, ",") .. "]"`));
// The item ids the evolution table uses on a species (lib/randomizer.lua M.stones)
const stoneIds = async (e) => new Set(JSON.parse(await e.lua(`local o = {}
  for it in pairs(require("lib.randomizer").stones(coop.client.env.mem)) do o[#o + 1] = it end
  return "[" .. table.concat(o, ",") .. "]"`)));
const sig = (l) => l.map((x) => `${x.a}:${x.it}`).join(',');
const BALL = K.ITEM_POKE_BALL ?? 4;

// The checks of (2) and (4) over one game's lists against the defaults
function judge(now, def, stones) {
  const len = now.length === def.length && now.every((x, i) => x.a === def[i].a && x.g === def[i].g);
  const bad = now.filter((x) => x.key || x.hm || x.price === 0 || x.it === 0);
  const twice = now.filter((x, i) => now.some((y, j) => j < i && y.g === x.g && y.it === x.it));
  const balls = def.every((x, i) => x.it !== BALL || now[i].it === BALL);
  const stays = (it) => it === BALL || stones.has(it);
  const kept = def.every((x, i) => !stones.has(x.it) || now[i].it === x.it);
  const sold = def.filter((x) => stones.has(x.it)).length;
  const moved = now.filter((x, i) => !stays(def[i].it) && x.it !== def[i].it).length;
  return { len, bad: bad.length, twice: twice.length, balls, kept, sold, moved, others: def.filter((x) => !stays(x.it)).length };
}

// Opens the game's own mart on `list` (the in-memory script `pokemart list; end`, started as a scene like the bench's teleport) and
// presses A until one more of `item` is in the bag (BUY, the first item, one, YES), then B until the overworld is free again
async function buyFirst(d, e, list, item) {
  const before = await bagCount(e, item);
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local b = string.pack("<BI4B", 0x86, ${list}, 0x02)
    for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base })`);
  await d.step(60);
  let presses = 0;
  for (; presses < 40 && (await bagCount(e, item)) === before; presses++) { await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(26); }
  const bought = (await bagCount(e, item)) - before;
  for (let i = 0; i < 30; i++) {
    if ((await inOverworld(e)) && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2 && (await e.r8(SYM.sLockFieldControls)) === 0) break;
    await e.keys(KEY.B); await d.step(4); await e.keys(0); await d.step(26);
  }
  return { bought, presses };
}

export default async function (t, states) {
  t.note('invented setup: FLAG_SYS_POKEMON_GET cleared by hand when the state has it; the money set to 999999 in both games; the mart opened by an in-memory `pokemart` of the list (the clerk\'s own command), not by walking to a clerk');
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      if ((await e.lua(`return tostring(coop.client.save:flag(${POKEMON_GET}))`)) === '1') { t.note('the state has the game started: FLAG_SYS_POKEMON_GET cleared by hand'); await setStarted(e, 0); }
      await e.lua('coop.client.save:set_money(999999)');
    }
    await d.step(40);
    const both = async () => [await marts(d.A), await marts(d.B)];

    // (1) the defaults
    const def = await both();
    const lists = new Set(def[0].map((x) => x.g)).size;
    t.check('(1) defaults: the same mart lists in both games, no key item sold', def[0].length >= 100 && lists >= 20 && sig(def[0]) === sig(def[1])
      && def[0].every((x) => !x.key && !x.hm), `${def[0].length} items in ${lists} marts`);

    const stones = await stoneIds(d.A);

    // (2) on
    await rule(d, 'rnd_seed', SEED);
    await rule(d, 'rnd_shops', 'on');
    await d.step(60);
    const on = await both();
    const j = judge(on[0], def[0], stones);
    t.check('(2) on: the same lists in both games, as long as before; no key item, HM or free item; no item twice in a mart; the Poké Balls stay; most items changed',
      sig(on[0]) === sig(on[1]) && j.len && j.bad === 0 && j.twice === 0 && j.balls && j.kept && j.moved >= j.others * 0.8,
      `${j.moved}/${j.others} changed; bad ${j.bad}, twice ${j.twice}, balls ${j.balls}, stones kept ${j.kept}; first mart ${on[0].filter((x) => x.g === 1).map((x) => x.it).join(',')} (was ${def[0].filter((x) => x.g === 1).map((x) => x.it).join(',')})`);

    // (2b) the stones: FireRed and LeafGreen sell them (Celadon), Emerald's marts are checked for what they have
    t.check('(2b) on: every evolution stone a mart sold is where it was, in both games', stones.size >= 5 && j.kept && judge(on[1], def[1], stones).kept
      && (K.POCKET_KEY_ITEMS !== 2 || j.sold >= 4), `${stones.size} stone ids, ${j.sold} mart slots sell one`);

    // (3) the game's own mart sells the drawn item, in each game: the first mart whose first item changed
    const first = on[0].find((x, i) => (i === 0 || on[0][i - 1].g !== x.g) && x.it !== def[0][i].it);
    const ra = await buyFirst(d, d.A, first.a, first.it);
    const rb = await buyFirst(d, d.B, first.a, first.it);
    t.check('(3) the mart opened on a changed list sells its drawn first item, in both games', ra.bought >= 1 && rb.bought >= 1,
      `mart ${first.g}: item ${first.it} (was ${def[0][on[0].indexOf(first)].it}); A bought ${ra.bought} in ${ra.presses} presses, B ${rb.bought} in ${rb.presses}`);

    // (4) another seed
    await rule(d, 'rnd_seed', SEED2);
    await d.step(60);
    const other = await both();
    const j2 = judge(other[0], def[0], stones);
    t.check('(4) another seed: other lists, the same in both games, the same rules', sig(other[0]) === sig(other[1]) && sig(other[0]) !== sig(on[0])
      && j2.len && j2.bad === 0 && j2.twice === 0 && j2.balls && j2.kept, `first mart ${other[0].filter((x) => x.g === 1).map((x) => x.it).join(',')}`);

    // (5) off
    await rule(d, 'rnd_shops', 'off');
    await d.step(60);
    t.check('(5) off: the original lists in both games', sig(await marts(d.A)) === sig(def[0]) && sig(await marts(d.B)) === sig(def[0]));
  } finally {
    await d.close();
  }
}
