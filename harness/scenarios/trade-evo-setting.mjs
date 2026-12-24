// SPDX-License-Identifier: GPL-3.0-or-later

// trade-evo-setting: trade_evo proven by what the game does. A Kadabra at level 36 takes a Rare Candy from the bag and the
// game's own level-up evolves it at 37; a King's Rock used from the bag on a Poliwhirl evolves it into Politoed like a stone.
// The control, the default "trade": neither happens. The host's game in a room, the partner idle.
// Invented memory setup (it does not exist in the game): the Pokemon, the items pocket holding one item, and the National
// Dex rule (FireRed cancels an evolution into a later species without it).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, giveItem, bagAt, bagSlots, partyMon, inOverworld } from '../lib/game.mjs';
import { rule } from './balance-exp-vs-solo.mjs';
import { START_CURSOR, START_COUNT, START_ACTIONS } from './joint-save.mjs';
import { REC } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'trade_evo "also": Kadabra evolves at 37 and a trade item works like a stone; "trade": neither';
export const skip = () => (REC.lacks.includes('trade_evo') ? `trade_evo is not offered on ${REC.id} (lua/data/roms.lua lacks)` : null);

const RARE_CANDY = 68, KINGS_ROCK = 187, EVERSTONE = 195;
const KADABRA = 64, ALAKAZAM = 65, POLIWHIRL = 61, POLITOED = 186;
const POLI = { species: POLIWHIRL, level: 30, exp: 22000, hp: 90, stat: 60 };
const MENU_ACTION_BAG = 2;

const tap = async (d, e, key, after = 40) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(after); };

// want: the species that ends the wait; move: for a PP item, the move of the list it is used on (0..3)
export async function useFirstItem(d, e, item, want, move = null) {
  const base = await bagAt(e, 'items');
  for (let i = 0; i < bagSlots('items'); i++) await e.w32(base + 4 * i, 0);
  await giveItem(e, item, 1, 'items');
  await d.step(30);
  await tap(d, e, KEY.START);
  const n = await e.r8(START_COUNT);
  const at = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_BAG);
  if (at < 0) throw new Error('no BAG in the start menu');
  for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== at; i++) await tap(d, e, KEY.DOWN, 10);
  await tap(d, e, KEY.A, 120); // the bag, on its items pocket
  await tap(d, e, KEY.A); // the item
  await tap(d, e, KEY.A, 120); // USE (the party), or the item's first other action
  await tap(d, e, KEY.A, 120); // the Pokemon
  if (move !== null) for (let i = 0; i < move; i++) await tap(d, e, KEY.DOWN, 20);
  if (move !== null) for (let i = 0; i < 6 && (await e.r16(base)) === item; i++) await tap(d, e, KEY.A, 60);
  else for (let i = 0; i < 24 && (await partyMon(e, 0)).species !== want; i++) await tap(d, e, KEY.A, 60);
  await d.step(600); // the rest of the scene, which B would cancel
  for (let i = 0; i < 40 && !(await inOverworld(e)); i++) await tap(d, e, KEY.B, 60);
  return { ...(await partyMon(e, 0)), left: await e.r16(await bagAt(e, 'items')) }; // left: the pocket's first item id (0 = spent)
}

async function play(states, value, mon, item, want) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await givePokemon(d.A, mon);
    await d.connect(); // the mod goes into a game when it joins a room
    await d.A.lua('coop.client.pair.rules = { national_dex = true } return "ok"');
    if (value) await rule(d, 'trade_evo', `"${value}"`);
    await d.step(60);
    return await useFirstItem(d, d.A, item, want);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const cases = [
    ['a Rare Candy takes Kadabra to 37', { species: KADABRA, level: 36, exp: 45000, hp: 90, stat: 60 }, RARE_CANDY, ALAKAZAM, 37],
    ["a King's Rock used on Poliwhirl", POLI, KINGS_ROCK, POLITOED, 30],
  ];
  for (const [what, mon, item, want, level] of cases) {
    const off = await play(states, null, mon, item, want);
    t.check(`"trade" (default): ${what} and it stays species ${mon.species}`, off.species === mon.species && off.level === level,
      `species ${off.species} level ${off.level}`);
    const on = await play(states, 'also', mon, item, want);
    t.check(`"also": ${what} and it becomes species ${want}`, on.species === want && on.level === level, `species ${on.species} level ${on.level}`);
    if (item === KINGS_ROCK) t.check('"also": the King\'s Rock is spent, once; "trade" keeps it', on.left === 0 && off.left === item,
      `item left in the pocket: "also" ${on.left}, "trade" ${off.left}`);
  }
  for (const [what, mon] of [['an Everstone holder', { ...POLI, item: EVERSTONE }], ['a Pokemon it does nothing for', { ...POLI, species: KADABRA }]]) {
    const r = await play(states, 'also', mon, KINGS_ROCK, POLITOED);
    t.check(`"also": the King's Rock on ${what} is refused and kept`, r.species === mon.species && r.left === KINGS_ROCK,
      `species ${r.species}, item left ${r.left}`);
  }
}
