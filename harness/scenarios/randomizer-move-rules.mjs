// SPDX-License-Identifier: GPL-3.0-or-later

// randomizer-move-rules: the randomizer's move rules in both games, on Route 102 before the first Pokémon.
// rnd_start_moves = damaging: the first four moves of every learnset (a level-5 Pokémon keeps the last four it was given) are different
// damaging moves learned at level 1. rnd_ban_moves = on: the one-hit KOs, Dragon Rage and Sonic Boom are in no learnset. rnd_metronome = on:
// every learnset entry is Metronome. All three combine with rnd_moves (type, total) and with each other: Metronome wins over the rest.
// (1) the defaults: the same lists in both games; the banned moves are in some lists; a starter does not know four damaging moves at level 5;
// (2) rnd_start_moves: the same lists in both games; each starter at level 5 knows four different damaging moves; so does the start of every
// list with four entries or more; the levels after the fourth entry are 6 or more; (3) rnd_ban_moves, alone and with rnd_moves total: no
// banned move in any list, the levels stay, what was not banned stays (alone); (4) rnd_metronome: every entry is Metronome, the levels
// stay, also with the other two rules on; (5) everything off: the originals.
import { Duo } from '../lib/duo.mjs';
import { K } from '../lib/addr.mjs';
import { rule, setStarted, absentWhy } from './randomizer-scaled-wild.mjs';

export const title = 'randomizer move rules: four damaging moves at the start, banned moves out of every list, Metronome only';
export const unlocked = true;
export const skip = () => absentWhy(['rnd_start_moves', 'rnd_ban_moves', 'rnd_metronome']);

const SEED = 123, POKEMON_GET = K.FLAG_SYS_POKEMON_GET ?? 0x860;
const BANNED = new Set([12, 32, 90, 329, 82, 49]), METRONOME = 118;

// One game: { lists: [[entry...]...] one per species with a learnset (entry = level << 9 | move), starters: [species...], power: [power of move m...] }
const snapshot = async (e) => JSON.parse(await e.lua(`local rnd = require("lib.randomizer"); local m = coop.client.env.mem
  local addrs, grp = rnd.learnset_addrs(m) -- the very lists the plan edits: one per species table, in order
  local lists, cur, last = {}, nil, nil
  for i, a in ipairs(addrs) do
    if grp[i] ~= last then
      last = grp[i]; cur = {}; lists[#lists + 1] = cur
    end
    cur[#cur + 1] = m.read16(a)
  end
  for i, l in ipairs(lists) do lists[i] = "[" .. table.concat(l, ",") .. "]" end
  local sa = rnd.starter_addrs()
  local st, seen = {}, {}
  for i, a in ipairs(sa) do
    local slot = rnd.STARTER_SLOT[i]
    if not seen[slot] then seen[slot] = true; st[#st + 1] = m.read16(a) end
  end
  local pw = {}
  for mv = 0, 354 do pw[#pw + 1] = m.read8(rnd.MOVES + mv * 12 + 1) end
  local sl = {}
  for _, s in ipairs(st) do
    local p = m.read32(rnd.LEARNSETS + s * 4)
    local l = {}
    for j = 0, 63 do
      local v = m.read16(p + j * 2)
      if v == 0xFFFF then break end
      l[#l + 1] = v
    end
    sl[#sl + 1] = "[" .. table.concat(l, ",") .. "]"
  end
  return '{"lists":[' .. table.concat(lists, ",") .. '],"starters":[' .. table.concat(st, ",") .. '],"starterLists":[' .. table.concat(sl, ",")
    .. '],"power":[' .. table.concat(pw, ",") .. ']}'`));

const lv = (v) => v >> 9, mv = (v) => v & 0x1FF;
const flat = (snap) => snap.lists.map((l) => l.join(' ')).join('|');
const damaging = (snap, move) => snap.power[move] > 1;
// the moves a Pokémon of level 5 knows from a list: the game gives them in order and keeps the last four
function knownAt5(list) {
  const known = [];
  for (const v of list) if (lv(v) <= 5) { known.push(mv(v)); if (known.length > 4) known.shift(); }
  return known;
}
const fourDamaging = (snap, list) => { const k = knownAt5(list); return k.length === 4 && new Set(k).size === 4 && k.every((x) => damaging(snap, x)); };
const bannedCount = (snap) => snap.lists.reduce((n, l) => n + l.filter((v) => BANNED.has(mv(v))).length, 0);
const metronomeCount = (snap) => snap.lists.reduce((n, l) => n + l.filter((v) => mv(v) === METRONOME).length, 0);
const entries = (snap) => snap.lists.reduce((n, l) => n + l.length, 0);
// the levels of every entry, in order
const levels = (snap) => snap.lists.map((l) => l.map(lv).join(',')).join('|');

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
    const off = { rnd_moves: 'off', rnd_start_moves: 'off', rnd_ban_moves: 'off', rnd_metronome: 'off' };

    // (1) the defaults
    const def = await both();
    const startersBad = def[0].starterLists.filter((l) => !fourDamaging(def[0], l)).length;
    t.check('(1) defaults: the same lists in both games; the banned moves are in some lists; not every starter knows four damaging moves at level 5; no Metronome-only list',
      flat(def[0]) === flat(def[1]) && bannedCount(def[0]) > 0 && startersBad > 0 && metronomeCount(def[0]) < entries(def[0]) / 20 && def[0].starters.length === 3,
      `lists ${def[0].lists.length}, entries ${entries(def[0])}, banned entries ${bannedCount(def[0])}, starters without four damaging ${startersBad} of 3`);

    // (2) rnd_start_moves
    await rule(d, 'rnd_seed', SEED);
    const start = await set({ rnd_start_moves: 'damaging' });
    const starters = (snap) => snap.starterLists.filter((l) => fourDamaging(snap, l)).length;
    const bad = start[0].lists.filter((l) => l.length >= 4 && !fourDamaging(start[0], l)).length;
    const late = start[0].lists.filter((l) => l.slice(4).some((v) => lv(v) < 6)).length;
    const first = start[0].lists.filter((l) => l.length >= 4 && !l.slice(0, 4).every((v) => lv(v) === 1)).length;
    t.check('(2) rnd_start_moves: the same lists in both games; each starter at level 5 knows four different damaging moves; so does every list of four entries or more',
      flat(start[0]) === flat(start[1]) && starters(start[0]) === 3 && starters(start[1]) === 3 && bad === 0 && flat(start[0]) !== flat(def[0]),
      `starters ${starters(start[0])} of 3, lists that do not ${bad} of ${start[0].lists.length}`);
    t.check('(2) the first four entries are learned at level 1, the later ones at level 6 or more, and every list stays sorted',
      first === 0 && late === 0 && start[0].lists.every((l) => l.every((v, i) => i === 0 || lv(v) >= lv(l[i - 1]))),
      `lists with a first four not at level 1: ${first}, with an early later entry: ${late}`);

    // (3) rnd_ban_moves
    const ban = await set({ ...off, rnd_ban_moves: 'on' });
    let kept = 0, wrongLevel = 0;
    ban[0].lists.forEach((l, i) => l.forEach((v, j) => {
      const o = def[0].lists[i][j];
      if (lv(v) !== lv(o)) wrongLevel++;
      if (!BANNED.has(mv(o)) && v === o) kept++;
    }));
    const keepable = def[0].lists.reduce((n, l) => n + l.filter((v) => !BANNED.has(mv(v))).length, 0);
    t.check('(3) rnd_ban_moves: the same lists in both games; no banned move in any list; the levels stay; every allowed entry stays as it was',
      flat(ban[0]) === flat(ban[1]) && bannedCount(ban[0]) === 0 && bannedCount(ban[1]) === 0 && wrongLevel === 0 && kept === keepable && flat(ban[0]) !== flat(def[0]),
      `banned entries before ${bannedCount(def[0])}, after ${bannedCount(ban[0])}; allowed entries kept ${kept} of ${keepable}`);
    const bt = await set({ ...off, rnd_ban_moves: 'on', rnd_moves: 'total' });
    const plain = await set({ ...off, rnd_moves: 'total' });
    t.check('(3) rnd_ban_moves with rnd_moves total: the same lists in both games, no banned move in any list, and the plain total draw does hold some',
      flat(bt[0]) === flat(bt[1]) && bannedCount(bt[0]) === 0 && bannedCount(plain[0]) > 0 && levels(bt[0]) === levels(def[0]),
      `plain total draw banned entries ${bannedCount(plain[0])}`);

    // (4) rnd_metronome
    const met = await set({ ...off, rnd_metronome: 'on' });
    t.check('(4) rnd_metronome: the same lists in both games; every entry of every list is Metronome; the levels stay',
      flat(met[0]) === flat(met[1]) && metronomeCount(met[0]) === entries(met[0]) && levels(met[0]) === levels(def[0]),
      `entries ${entries(met[0])}, Metronome ${metronomeCount(met[0])}`);
    const all = await set({ ...off, rnd_metronome: 'on', rnd_ban_moves: 'on', rnd_start_moves: 'damaging', rnd_moves: 'total' });
    t.check('(4) rnd_metronome with the ban, the start moves and rnd_moves total: Metronome only, as without them',
      flat(all[0]) === flat(all[1]) && flat(all[0]) === flat(met[0]));

    // (5) everything off
    const back = await set(off);
    t.check('(5) every option off: the originals in both games', flat(back[0]) === flat(def[0]) && flat(back[1]) === flat(def[0]));
  } finally {
    await d.close();
  }
}
