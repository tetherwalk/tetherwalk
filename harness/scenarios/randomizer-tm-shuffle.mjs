// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-tm-shuffle: the randomizer's TM move shuffle in both games, on Route 102 before the first Pokémon.
// rnd_tm_moves = on shuffles the 50 TM moves among TM01-50 (the table IsMoveHm reads, pret's sTMHMMoves); each TM's description pointer
// (gItems[TM].description) and every species' TM compatibility bit go with its move; the HMs never change.
// (1) the defaults: both games hold the same original table; (2) on: the same TM moves in both games, a permutation of the originals,
// most TMs teach another move, the HMs as they were, the descriptions and the compatibility moved with the moves; (3) another seed is
// another shuffle, the same in both; (4) with rnd_tms on as well: the same shuffle; (5) off: the originals, descriptions and bits included.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer TM moves: the same TM moves in both games, descriptions and compatibility follow, HMs stay';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_tm_moves']);

const SEED = 123, SEED2 = 77, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;

// One game: the 58 moves (TM01-50, HM01-08), the 50 TM description pointers, and each species' TM01-50 bits as a 50-character string
const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local t = rnd.tm_move_table(m)
  if not t then return '{"moves":[]}' end
  local A = require("data.symbols").addr
  local mv, ds, bits = {}, {}, {}
  for i = 0, 57 do mv[#mv + 1] = m.read16(t + i * 2) end
  for i = 0, 49 do ds[#ds + 1] = m.read32(A.gItems + (339 - 50 + i) * 44 + 20) end
  for s = 0, 411 do
    local b = {}
    for k = 0, 49 do b[#b + 1] = (m.read8(rnd.TMHM + s * 8 + k // 8) >> (k % 8)) & 1 end
    bits[#bits + 1] = '"' .. table.concat(b) .. '"'
  end
  return '{"table":' .. t .. ',"moves":[' .. table.concat(mv, ",") .. '],"descs":[' .. table.concat(ds, ",") .. '],"bits":[' .. table.concat(bits, ",") .. ']}'`));

const key = (s) => `${s.moves.join(',')}|${s.descs.join(',')}|${s.bits.join(',')}`;

// The shuffle's map (TM i teaches the move TM k taught) and whether the descriptions and every species' bits follow it
function follows(now, def) {
  const k = now.moves.slice(0, 50).map((m) => def.moves.indexOf(m));
  const perm = new Set(k).size === 50 && k.every((x) => x >= 0 && x < 50);
  const desc = k.every((x, i) => now.descs[i] === def.descs[x]);
  const bits = now.bits.every((b, s) => k.every((x, i) => b[i] === def.bits[s][x]));
  const hms = now.moves.slice(50).join() === def.moves.slice(50).join();
  return { perm, desc, bits, hms, moved: k.filter((x, i) => x !== i).length };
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

    // (1) the defaults
    const def = await both();
    const hm = def[0].moves.slice(50).join(',');
    t.check('(1) defaults: the same original TM table in both games (found through IsMoveHm, the HM moves at +100)',
      def[0].moves.length === 58 && hm === '15,19,57,70,148,249,127,291' && key(def[0]) === key(def[1]) && new Set(def[0].descs).size === 50,
      `table 0x${def[0].table?.toString(16)}, TM01 ${def[0].moves[0]}, TM26 ${def[0].moves[25]}`);

    // (2) on
    await rule(d, 'rnd_seed', SEED);
    const on = await set({ rnd_tm_moves: 'on' });
    const f = follows(on[0], def[0]);
    t.check('(2) on: the same TM moves in both games; a permutation of the 50, most moved; HMs stay; descriptions and compatibility follow the move',
      key(on[0]) === key(on[1]) && f.perm && f.moved >= 40 && f.hms && f.desc && f.bits,
      `TM01-05 ${on[0].moves.slice(0, 5).join(',')} (was ${def[0].moves.slice(0, 5).join(',')}), ${f.moved} moved, desc ${f.desc}, bits ${f.bits}`);

    // (3) another seed
    await rule(d, 'rnd_seed', SEED2);
    await d.step(40);
    const other = await both();
    const f2 = follows(other[0], def[0]);
    t.check('(3) another seed: the same TM moves in both games, another shuffle', key(other[0]) === key(other[1]) && f2.perm && f2.desc && f2.bits
      && other[0].moves.slice(0, 50).join() !== on[0].moves.slice(0, 50).join(), `TM01-05 ${other[0].moves.slice(0, 5).join(',')}`);
    await rule(d, 'rnd_seed', SEED);

    const j19 = await set({ rnd_tms: 'random' });
    t.check('(4) with rnd_tms random: the same shuffle as (2), the same bits in both games',
      key(j19[0]) === key(j19[1]) && j19[0].moves.join() === on[0].moves.join() && j19[0].descs.join() === on[0].descs.join() && j19[0].bits.join() !== on[0].bits.join());
    await rule(d, 'rnd_tms', 'off');

    // (5) every option off
    const back = await set({ rnd_tm_moves: 'off' });
    t.check('(5) rnd_tm_moves off: the original moves, descriptions and compatibility in both games', key(back[0]) === key(def[0]) && key(back[1]) === key(def[0]));
  } finally {
    await d.close();
  }
}
