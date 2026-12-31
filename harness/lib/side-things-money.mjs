// SPDX-License-Identifier: GPL-3.0-or-later

// Money and exchange of the side-content walk (harness/walk-people.mjs): FireRed's shop, vending machine, coin counter, prize
// counters and in-game trades, each done by keys. Money, coins, the Pokedex and the party are invented setup.
import { sym, REC } from './addr.mjs';
import { KEY } from './emu.mjs';
import { giveItem, givePokemon, bagAt, bagSlots, partyMon, MON, PLAYER_PARTY, PLAYER_PARTY_COUNT } from './game.mjs';
import { talk, converse, choose, wait, tap, toMember, screen, until, takeItem, roomIn, setMoney, setCoins, party } from './side-act.mjs';
import { person } from './side-things-gifts.mjs';

const POTION = 13, FRESH_WATER = 26, COIN_CASE = 260, TM13 = 301, SMOKE_BALL = 194, ABRA = 63, SPEAROW = 21, NIDORAN_M = 32;
const MR_MIME = 122, FARFETCHD = 83, NIDORAN_F = 29;
const range = (from, to, ...not) => Array.from({ length: to - from + 1 }, (_, i) => from + i).filter((x) => !not.includes(x));
const POCKETS = { items: range(14, 72, 26, 52), tms: range(289, 346, 301) };

// --- the shop: BUY the second row (Potion), or SELL the first item of the bag ----------------------------------------------
// a counter the partner is at answers nobody: asked again a while
async function* answered(c) {
  for (let i = 0; i < 30; i++) { // a purchase with five questions takes its time
    if (yield* talk(c.e, c.dir, 2)) return true;
    if (!i) c.notes.push(`${'AB'[c.k]}: the first press did nothing`);
    yield* wait(30);
  }
  return false;
}
async function* atCounter(c) {
  if (!(yield* answered(c))) return false;
  yield* wait(30); // "May I help you?" and the menu
  return true;
}
async function* leave(c) {
  if (!(yield* until(async () => (await screen(c.e)).free, { key: KEY.B, every: 8, max: 400 }))) c.notes.push(`${'AB'[c.k]}: still held at the end`);
}
async function* buy(c) {
  if (!(yield* atCounter(c))) return;
  yield* tap(KEY.A, 8);
  yield* wait(50); // the list fades in
  yield* tap(KEY.DOWN, 6);
  yield* tap(KEY.A, 40); // how many
  yield* tap(KEY.A, 6); // that will be
  yield* until(async () => (await screen(c.e)).yesno, { max: 60 });
  yield* wait(4);
  yield* tap(KEY.A, 30); // yes
  yield* tap(KEY.A, 16); // here you are
  yield* leave(c);
}
async function* sell(c) {
  if (!(yield* atCounter(c))) return;
  yield* tap(KEY.DOWN, 4);
  yield* tap(KEY.A, 60); // the bag
  yield* tap(KEY.A, 30); // how many
  yield* tap(KEY.A, 40); // I can pay
  yield* tap(KEY.A, 30); // yes
  yield* tap(KEY.A, 20); // turned over
  yield* leave(c);
}

// a script menu picked once, left with B when it comes back
const pick = (want) => async function* multi(c) {
  if (c.picked) { yield* tap(KEY.B, 8); return; }
  c.picked = true;
  yield* wait(4);
  yield* choose(c.e, want);
};
// After the pick only B: an A on a text would take the first row of a menu that comes back;
// before it an A only now and then: a press as the menu opens takes its first row unseen
const afterPick = (c, s) => (s.multi || s.yesno ? null : (async function* () { yield* tap(c.picked ? KEY.B : KEY.A, c.picked ? 3 : 24); return true; })());
const menuPerson = (want) => async function* act(c) { if (yield* answered(c)) yield* person(Object.assign(c, { multi: pick(want), screens: afterPick })); };

// --- setups --------------------------------------------------------------------------------------------------------------
async function emptyPocket(e, pocket) {
  const b = await e.rr(await bagAt(e, pocket), 4 * bagSlots(pocket)), ids = [];
  for (let i = 0; i < b.length; i += 4) if (b.readUInt16LE(i)) ids.push(b.readUInt16LE(i));
  for (const id of ids) await takeItem(e, id);
}
// `n` more of a species behind the party's last one
async function addMon(e, species, level, n = 1) {
  const have = await e.r8(PLAYER_PARTY_COUNT);
  for (let i = have; i < Math.min(6, have + n); i++) await givePokemon(e, { species, level, slot: i, count: i + 1 });
}
// a party of six leaves its last one behind, so that one more fits
async function fifth(e) { if (await e.r8(PLAYER_PARTY_COUNT) === 6) { await e.w8(PLAYER_PARTY_COUNT, 5); for (let i = 0; i < MON.bytes; i += 4) await e.w32(PLAYER_PARTY + 5 * MON.bytes + i, 0); } }
const thing = (o) => ({ flags: {}, leg: 'home', invented: 'money, coins, bag and party set', ...o });
const shop = (o) => thing({ map: 'ViridianCity_Mart', lid: 1, spots: [{ x: 4, y: 3, dir: 'LEFT' }], ...o });
const prize = (lid, o) => thing({
  map: 'CeladonCity_GameCorner_PrizeRoom', lid, answers: [true, false], act: menuPerson(0), set: [0x243],
  async setup({ e }) { await takeItem(e, COIN_CASE); await giveItem(e, COIN_CASE, 1, 'key'); await setCoins(e, 5000); for (const x of o.take ?? []) await takeItem(e, x); await o.more?.(e); },
  ...o,
});

// the party screen of a partner with nothing of its own to do: its own last Pokemon
const partyPick = (slot) => {
  const going = [null, null], traded = [false, false];
  let t = 0;
  return async (k, s) => {
    if (!going[k]) {
      // (the field comes back between the party screen and the trade's scene, so this is never taken back)
      // the trade's own scene has texts to read, off the field
      if (!s.is('CB2_UpdatePartyMenu')) return traded[k] && !s.overworld ? (++t % 6 ? 0 : KEY.A) : null; // never on the field: A would talk again
      traded[k] = true;
      going[k] = (function* () { yield* wait(3); yield* toMember(slot.get(k), 1); yield* tap(KEY.A, 8); })();
    }
    const r = going[k].next();
    if (r.done) { going[k] = null; return 0; }
    return r.value;
  };
};

// --- in-game trades: give the party's last Pokemon, get the other one -------------------------------------------------------
// waits until the object `lid` stands at (x, y) (pret struct ObjectEvent: 0x24 bytes, localId at 8, the tile + 7 at 0x10)
async function* back(e, lid, x, y) {
  for (let i = 0; i < 400; i++) {
    const t = await e.rr(sym('gObjectEvents'), 16 * 0x24);
    for (let at = 0; at < t.length; at += 0x24) if ((t[at] & 1) && t[at + 8] === lid && t.readInt16LE(at + 0x10) === x + 7 && t.readInt16LE(at + 0x12) === y + 7) return;
    yield 0;
  }
}
function trade(id, map, lid, flag, give, get, ways, more = {}) {
  const slot = new Map();
  return thing({
    id, map, lid, ways, clear: [flag], flags: { [flag]: 1 }, gain: {}, answers: [true], no: [false], ...more,
    invented: 'trade flag cleared, the asked species added to the party',
    async setup({ e, k }) { await fifth(e); await addMon(e, give, 12); slot.set(k, (await e.r8(PLAYER_PARTY_COUNT)) - 1); },
    async* act(c) {
      let at = false;
      c.screens = (ctx, s) => {
        if (!s.is('CB2_UpdatePartyMenu') || at) return null;
        at = true;
        return (async function* () {
          yield* wait(10);
          yield* toMember(slot.get(ctx.k));
          yield* tap(KEY.A, 20);
          return true;
        })();
      };
      c.d.idle = partyPick(slot); // a shared scene: the partner's game asks for its own too
      // one who walks about is waited for at its own tile (a press into the empty tile would walk on)
      // (Radical Red's walks more: turned to it and asked the moment it stands there)
      if (more.wanderer) {
        yield* back(c.e, ...more.wanderer);
        for (let i = 0; REC.id === 'rr41' && i < 30 && (await screen(c.e)).free; i++) { yield* back(c.e, ...more.wanderer); yield KEY.UP; yield KEY.A; yield* wait(4); }
      }
      if (!(yield* talk(c.e, c.dir))) { c.notes.push(`${'AB'[c.k]}: the first press did nothing`); if (!(yield* talk(c.e, c.dir))) return; }
      if (!(yield* converse(c, { max: 1600 }))) c.notes.push(`${'AB'[c.k]}: still held at the end of the conversation`);
    },
    async check({ e, k, problems }) {
      const has = await party(e), who = 'AB'[k];
      const mon = await partyMon(e, slot.get(k));
      if (mon.species !== get || has.filter((x) => x === give).length) problems.push(`${who}: party ${has.join(' ')}, wanted ${get} for ${give}`);
    },
  });
}

const FIRERED = [
  shop({
    id: 'mart-buy', ways: ['same', 'full', 'cut'], act: buy, gain: { bag: { [POTION]: 1 }, money: -300 },
    async setup({ e }) { await takeItem(e, POTION); await setMoney(e, 50000); },
    ...roomIn('items', POCKETS.items),
  }),
  shop({
    id: 'mart-sell', ways: ['late10', 'town'], act: sell, gain: { bag: { [POTION]: -1 }, money: 150 },
    async setup({ e }) { await emptyPocket(e, 'items'); await giveItem(e, POTION, 5); await setMoney(e, 1000); },
  }),
  thing({
    id: 'vending', map: 'CeladonCity_DepartmentStore_Roof', at: [10, 3], spots: [{ x: 10, y: 4, dir: 'UP' }, { x: 11, y: 4, dir: 'UP' }],
    ways: ['turns', 'same', 'full'], act: menuPerson(0), gain: { bag: { [FRESH_WATER]: 1 }, money: -200 },
    async setup({ e }) { await takeItem(e, FRESH_WATER); await setMoney(e, 50000); },
    ...roomIn('items', POCKETS.items),
  }),
  thing({
    id: 'coins', map: 'CeladonCity_GameCorner', lid: 2, set: [0x243], ways: ['menu', 'late60'], act: menuPerson(0), answers: [true],
    gain: { coins: 50, money: -1000 },
    async setup({ e }) { await takeItem(e, COIN_CASE); await giveItem(e, COIN_CASE, 1, 'key'); await setCoins(e, 0); await setMoney(e, 50000); },
  }),
  prize(5, { id: 'prize-item', ways: ['noYes', 'full'], gain: { bag: { [SMOKE_BALL]: 1 }, coins: -800 }, take: [SMOKE_BALL], no: [false], ...roomIn('items', POCKETS.items) }),
  prize(4, { id: 'prize-tm', ways: ['reopen', 'cut'], gain: { bag: { [TM13]: 1 }, coins: -4000 }, take: [TM13] }),
  prize(3, { id: 'prize-mon', ways: ['turns', 'battle'], gain: { party: 1, coins: -180 } }),
  prize(3, { id: 'prize-mon-boxed', ways: ['late10'], gain: { boxed: 1, coins: -180 }, more: (e) => addMon(e, SPEAROW, 5, 6) }),
  thing({ // a paid gift: once per game, so a flag as well as the money
    id: 'magikarp', map: 'Route4_PokemonCenter_1F', lid: 2, ways: ['turns'], clear: [0x249], flags: { [0x249]: 1 },
    act: person, answers: [true, false], gain: { party: 1, money: -500 },
    async setup({ e }) { await setMoney(e, 50000); },
  }),
  trade('trade-mrmime', 'Route2_House', 2, 0x248, ABRA, MR_MIME, ['turns', 'noYes', 'noYesSwap'], { spots: [{ x: 7, y: 3, dir: 'UP' }, { x: 7, y: 3, dir: 'UP' }] }),
  trade('trade-farfetchd', 'VermilionCity_House2', 1, 0x24D, SPEAROW, FARFETCHD, ['same', 'town']),
  trade('trade-nido', 'UndergroundPath_NorthEntrance', 1, 0x24B, NIDORAN_M, NIDORAN_F, ['cut', 'reopen']),
  // the other six (FireRed's version of each; internal species ids of Kanto equal the Pokedex numbers)
  trade('trade-jynx', 'CeruleanCity_House3', 1, 0x24A, 61, 124, ['same']),
  trade('trade-nidorina', 'Route11_EastEntrance_2F', 1, 0x251, 33, 30, ['late10'], { wanderer: [1, 7, 3], spots: [{ x: 7, y: 4, dir: 'UP' }, { x: 7, y: 4, dir: 'UP' }] }),
  trade('trade-lickitung', 'Route18_EastEntrance_2F', 1, 0x257, 55, 108, ['battle', 'late60']),
  trade('trade-electrode', 'CinnabarIsland_PokemonLab_Lounge', 2, 0x274, 26, 101, ['menu']),
  trade('trade-tangela', 'CinnabarIsland_PokemonLab_Lounge', 3, 0x275, 48, 114, ['turns']),
  trade('trade-seel', 'CinnabarIsland_PokemonLab_ExperimentRoom', 1, 0x276, 77, 86, ['cut']),
];

// Radical Red 4.1: its own trades (the row behind the hooked GetInGameTradeSpeciesInfo: +4 what is given, +42 what is asked), the
// Magikarp seller's first offer, and the prize room's two sellers, who take money
const at = (x, y, dir) => ({ spots: [{ x, y, dir }, { x, y, dir }] });
const RADICAL = [
  shop({ // its second row there is the Great Ball
    id: 'mart-buy', ways: ['same', 'cut'], act: buy, gain: { bag: { 3: 1 }, money: -600 },
    async setup({ e }) { await takeItem(e, 3); await setMoney(e, 50000); },
  }),
  { ...FIRERED.find((t) => t.id === 'mart-sell'), gain: { bag: { [POTION]: -1 }, money: 37 } }, // a quarter of its price there
  { ...FIRERED.find((t) => t.id === 'vending'), ways: ['turns', 'same'] }, // its bag has room for everything: never full
  thing({
    id: 'magikarp', map: 'Route4_PokemonCenter_1F', lid: 2, ways: ['turns', 'late10'], clear: [0x98E, 0x98F, 0x990], flags: { 0x98E: 1 },
    act: person, answers: [true, false], gain: { party: 1, money: -500 },
    async setup({ e }) { await setMoney(e, 50000); await fifth(e); },
  }),
  // the second offer, 75000 for a shiny one: the engine's own switch is up while it is given
  thing({
    id: 'magikarp-shiny', map: 'Route4_PokemonCenter_1F', lid: 2, ways: ['same', 'reopen'], set: [0x98E], clear: [0x98F, 0x990], flags: { 0x98F: 1, 0x913: 0 },
    act: person, answers: [true, false], gain: { party: 1, money: -75000 },
    async setup({ e }) { await setMoney(e, 100000); await fifth(e); },
    async check({ e, k, problems }) { // shiny by the identity: the trainer's two halves against the personality's (pret IsShinyOtIdPersonality)
      const m = await e.rr(PLAYER_PARTY + 5 * MON.bytes, 8), x = m.readUInt16LE(0) ^ m.readUInt16LE(2) ^ m.readUInt16LE(4) ^ m.readUInt16LE(6);
      if (x >= 16) problems.push(`${'AB'[k]}: the Magikarp is not shiny (${x})`);
    },
  }),
  // a Dratini for money: the exclusive list, its first row, shiny, Hidden Ability, "is this correct?", a nickname
  ...[['prize-mon', false, ['same', 'cut']], ['prize-mon-shiny', true, ['turns', 'late10']]].map(([id, shiny, ways]) => thing({
    id, map: 'CeladonCity_GameCorner_PrizeRoom', lid: 4, ...at(2, 4, 'UP'), ways, act: menuPerson(0), answers: [true, shiny, false, true, false],
    gain: { party: 1, money: shiny ? -200000 : -100000 },
    async setup({ e }) { await setMoney(e, 900000); await fifth(e); },
  })),
  trade('trade-mrmime', 'Route2_House', 2, 0x248, 162, 1375, ['turns', 'noYes', 'noYesSwap'], at(7, 3, 'UP')),
  trade('trade-farfetchd', 'VermilionCity_House2', 1, 0x24D, 948, 1213, ['same', 'town']),
  trade('trade-nido', 'UndergroundPath_NorthEntrance', 1, 0x24B, 811, 1167, ['cut', 'reopen']),
  trade('trade-jynx', 'CeruleanCity_House3', 1, 0x24A, 1164, 508, ['same']),
  trade('trade-nidorina', 'Route11_EastEntrance_2F', 1, 0x274, 779, 848, ['late10'], { wanderer: [1, 7, 3], ...at(7, 4, 'UP') }),
  trade('trade-lickitung', 'Route18_EastEntrance_2F', 1, 0x257, 810, 1169, ['battle', 'late60']),
  trade('trade-electrode', 'CinnabarIsland_PokemonLab_Lounge', 2, 0x251, 789, 995, ['menu']),
];

export const THINGS = REC.id === 'rr41' ? RADICAL : FIRERED;

export { buy, fifth, menuPerson, shop };
