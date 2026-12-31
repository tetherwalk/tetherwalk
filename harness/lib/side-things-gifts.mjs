// SPDX-License-Identifier: GPL-3.0-or-later

// The one-time gifts of FireRed's side content (harness/walk-people.mjs). Flag and item numbers are pret's (flags.h, items.h,
// reference only). A thing: where it is, the invented setup, the keys (act), what each player has gained once both had it.
import { talk, converse, takeItem, roomIn } from './side-act.mjs';
import { giveItem, registerCaught } from './game.mjs';
import { REC } from './addr.mjs';

// A: talk and answer; one retry where the press did nothing (the partner was busy)
export async function* person(c) {
  if (!(yield* talk(c.e, c.dir))) { c.notes.push(`${'AB'[c.k]}: the first press did nothing`); if (!(yield* talk(c.e, c.dir))) return; }
  if (!(yield* converse(c))) c.notes.push(`${'AB'[c.k]}: still held at the end of the conversation`);
}

const ITEMS = Array.from({ length: 60 }, (_, i) => 13 + i).filter((x) => x !== 52); // medicines, balls aside: the items pocket's
const KEYS = [349, 353, 354, 355, 356, 357, 358, 359, 361, 362, 364, 365, 366, 367, 368, 370, 371, 372, 373, 374, 259, 265, 266, 267, 268, 269, 270, 271, 272, 273, 274, 275];
const TMS = Array.from({ length: 58 }, (_, i) => 289 + i).filter((x) => x !== 343);
const IDS = { items: ITEMS, key: KEYS, tms: TMS };

// a gift of one item: `pocket` where it goes, `flag` what says it was given, `caught` what an aide wants in the Pokedex
function gift(id, map, lid, flag, item, pocket, ways, more = {}) {
  const taken = [item, ...(more.drop ?? [])];
  return {
    id, map, lid, ways, clear: [flag, ...(more.clear ?? [])], flags: { [flag]: 1 }, gain: more.gain ?? { bag: { [item]: 1 } },
    act: person, answers: more.answers ?? [true], set: more.set, spots: more.spots,
    invented: `flag and item taken away${more.caught ? `, ${more.caught} species marked caught` : ''}`,
    async setup({ e }) {
      for (const x of taken) await takeItem(e, x);
      for (const [x, n] of more.give ?? []) await giveItem(e, x, n);
      for (let sp = 1; sp <= (more.caught ?? 0); sp++) await registerCaught(e, sp);
    },
    ...roomIn(pocket, IDS[pocket]),
  };
}

const FIRERED = [
  gift('aide-flash', 'Route2_EastBuilding', 1, 0x23B, 343, 'tms', ['turns', 'noYes', 'fullPartner'], { caught: 60 }),
  gift('aide-itemfinder', 'Route11_EastEntrance_2F', 2, 0x252, 261, 'key', ['same', 'cut'], { caught: 60 }),
  gift('aide-expshare', 'Route15_WestEntrance_2F', 1, 0x256, 182, 'items', ['late10', 'full', 'reopen'], { caught: 60 }),
  gift('aide-amuletcoin', 'Route16_NorthEntrance_2F', 3, 0x2FD, 189, 'items', ['late60', 'battle', 'fullPartner'], { caught: 60 }),
  gift('aide-everstone', 'Route10_PokemonCenter_1F', 5, 0x2FA, 195, 'items', ['menu', 'town'], { caught: 60 }),
  gift('bike-voucher', 'VermilionCity_PokemonFanClub', 1, 0x241, 352, 'key', ['noYes', 'town', 'same'], { clear: [0x271], drop: [360], spots: [{ x: 4, y: 4, dir: 'RIGHT' }] }),
  gift('bicycle', 'CeruleanCity_BikeShop', 1, 0x271, 360, 'key', ['turns', 'late10', 'menu', 'cut'],
    { set: [0x241], give: [[352, 1]], answers: [], gain: { bag: { 360: 1, 352: -1 } } }),
  gift('old-rod', 'VermilionCity_House1', 1, 0x240, 262, 'key', ['same', 'reopen', 'noYes']),
  gift('good-rod', 'FuchsiaCity_House2', 1, 0x244, 263, 'key', ['battle', 'cut', 'late60']),
  gift('super-rod', 'Route12_FishingHouse', 1, 0x255, 264, 'key', ['menu', 'late60', 'fullPartner']),
  gift('coin-case', 'CeladonCity_Restaurant', 4, 0x243, 260, 'key', ['town', 'full', 'turns'], { answers: [] }),
];

// Radical Red's own people at those places (read from the image's scripts): the aides ask for nothing, give at once and set their flag
// whatever the bag says, as in a game played alone, so a full bag is not played there; the house of the Old Rod gives the Good one, and
// Fuchsia's the Super Rod. The aide of Route 16 studies Mega Evolution and wants to be shown a Pokemon, and the fisherman of Route 12
// gives nothing to this team: both are in the notes.
const none = { answers: [] };
const RADICAL = [
  gift('aide-flash', 'Route2_EastBuilding', 1, 0x935, 343, 'tms', ['turns', 'menu', 'late10'], none),
  gift('aide-itemfinder', 'Route11_EastEntrance_2F', 2, 0x938, 261, 'key', ['same', 'cut'], none),
  gift('aide-expshare', 'Route15_WestEntrance_2F', 1, 0x999, 680, 'items', ['late10', 'reopen', 'battle'], { ...none, drop: [681], gain: { bag: { 680: 1, 681: 1 } } }),
  gift('aide-everstone', 'Route10_PokemonCenter_1F', 5, 0x1005, 195, 'items', ['menu', 'town'], none),
  ...FIRERED.filter((t) => t.id === 'bike-voucher' || t.id === 'bicycle'),
  gift('old-rod', 'VermilionCity_House1', 1, 0x244, 263, 'key', ['same', 'reopen', 'noYes']),
  gift('good-rod', 'FuchsiaCity_House2', 1, 0x255, 264, 'key', ['battle', 'cut', 'late60']),
  gift('coin-case', 'CeladonCity_Restaurant', 4, 0x96B, 115, 'items', ['town', 'turns', 'late60'], none),
];

export const THINGS = REC.id === 'rr41' ? RADICAL : FIRERED;
