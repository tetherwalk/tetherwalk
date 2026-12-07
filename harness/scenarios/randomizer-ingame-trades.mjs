// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-ingame-trades: the randomizer's in-game trades in both games, on Route 102 before the first Pokémon.
// rnd_trades = given changes the Pokémon each NPC trade gives (and its nickname, which becomes the new species' name); = both changes the
// one it asks for as well. The table is the game's own struct InGameTrade list (Emerald 4 trades, FireRed 9), found from the trade scene.
// (1) the defaults: both games hold the same original trades; (2) given: the same trades in both games, valid non-legendary species,
// the request and the OT's name untouched, the nickname is the new name; (3) both: the same given Pokémon as (2), another request, never
// the Pokémon it gives; (4) another seed is another draw; (5) every option off: the originals; (6) the other tables do not move (starters).
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer in-game trades: the same NPC trades in both games (given, both), nicknames follow';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_trades']);

const SEED = 123, SEED2 = 77, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

// One game: the trades [{ give, ask, nick: [11 bytes], ot: [11 bytes] }...] and the species names it knows ({ id: [11 bytes] }), the legendaries, the starters
const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local base, n = rnd.trade_table(m)
  if not base then return '{"trades":[],"names":{},"legend":[],"starters":[]}' end
  local function bytes(a, c) local t = {} for i = 0, c - 1 do t[#t + 1] = m.read8(a + i) end return "[" .. table.concat(t, ",") .. "]" end
  local out = {}
  for i = 0, n - 1 do
    local b = base + i * 60
    out[#out + 1] = '{"give":' .. m.read16(b + 12) .. ',"ask":' .. m.read16(b + 56) .. ',"nick":' .. bytes(b, 11) .. ',"ot":' .. bytes(b + 43, 11) .. '}'
  end
  local names = {}
  for s = 1, 411 do if rnd.valid(s) then names[#names + 1] = '"' .. s .. '":' .. bytes(rnd.NAMES + s * 11, 11) end end
  local leg = {}
  for s in pairs(rnd.LEGEND) do leg[#leg + 1] = s end
  table.sort(leg)
  local st = {}
  if rnd.STARTERS then for i = 0, 2 do st[#st + 1] = m.read16(rnd.STARTERS + i * 2) end end
  return '{"base":' .. base .. ',"trades":[' .. table.concat(out, ",") .. '],"names":{' .. table.concat(names, ",") .. '},"legend":[' .. table.concat(leg, ",") .. '],"starters":[' .. table.concat(st, ",") .. ']}'`));

const key = (snap) => snap.trades.map((x) => `${x.give}>${x.ask}:${x.nick.join('.')}`).join(',');
const gives = (snap) => snap.trades.map((x) => x.give).join(',');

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
    const valid = (s) => (s >= 1 && s <= 251) || (s >= 277 && s <= 411);

    // (1) the defaults
    const def = await both();
    const n = def[0].trades.length;
    t.check('(1) defaults: the same original trades in both games (Emerald has 4, FireRed 9)',
      n >= 4 && n <= 9 && key(def[0]) === key(def[1]) && def[0].trades.every((x) => valid(x.give) && valid(x.ask)), `${n} trades, first gives ${def[0].trades[0]?.give} for ${def[0].trades[0]?.ask}`);

    // (2) given
    await rule(d, 'rnd_seed', SEED);
    const given = await set({ rnd_trades: 'given' });
    const legend = new Set(def[0].legend);
    const nameOf = (snap, s) => snap.names[String(s)].join('.');
    t.check('(2) given: the same trades in both games; every Pokémon is a valid non-legendary species and most changed; the request and the OT stay; the nickname is its name',
      key(given[0]) === key(given[1]) && given[0].trades.length === n
        && given[0].trades.every((x, i) => valid(x.give) && !legend.has(x.give) && x.ask === def[0].trades[i].ask && x.ot.join() === def[0].trades[i].ot.join() && x.nick.join('.') === nameOf(given[0], x.give))
        && given[0].trades.filter((x, i) => x.give !== def[0].trades[i].give).length >= n - 2,
      `gives ${gives(given[0])} (was ${gives(def[0])})`);

    // (3) both
    const bth = await set({ rnd_trades: 'both' });
    t.check('(3) both: the same trades in both games; the Pokémon given are those of (2); the request changes too and is never the Pokémon given',
      key(bth[0]) === key(bth[1]) && gives(bth[0]) === gives(given[0])
        && bth[0].trades.every((x) => valid(x.ask) && x.ask !== x.give)
        && bth[0].trades.filter((x, i) => x.ask !== def[0].trades[i].ask).length >= n - 2,
      `asks ${bth[0].trades.map((x) => x.ask).join(',')} (was ${def[0].trades.map((x) => x.ask).join(',')})`);

    // (4) another seed
    await rule(d, 'rnd_seed', SEED2);
    await d.step(40);
    const other = await both();
    t.check('(4) another seed: the same trades in both games, another draw', key(other[0]) === key(other[1]) && key(other[0]) !== key(bth[0]), `gives ${gives(other[0])}`);
    await rule(d, 'rnd_seed', SEED);

    // (5) the starters are another table: with the trades on and nothing else, they stay
    t.check('(5) the trades alone do not move the starters', bth[0].starters.join() === def[0].starters.join());

    // (6) every option off
    const back = await set({ rnd_trades: 'off' });
    t.check('(6) rnd_trades off: the original trades in both games', key(back[0]) === key(def[0]) && key(back[1]) === key(def[0]));
  } finally {
    await d.close();
  }
}
