// SPDX-License-Identifier: GPL-3.0-or-later

// The still Pokemon of FireRed's side content and the ways each is played. Maps by name, objects by the map's local id.
// A thing: { id, leg: the whole run's leg whose end it starts from, map, lid }. Its flag is cleared in both games before
// (invented setup: the run may have been by). A way: [A, B], each { start, outcome, menu } as side-drive.mjs play() takes them.
const way = (name, a, b, more = {}) => ({ name, plan: [a, b], ...more });
const go = (outcome, start = 0, extra = {}) => ({ start, outcome, ...extra });
const idle = (extra = {}) => ({ start: null, ...extra });

export const WAYS = {
  alone: way('A catches, B looks on', go('catch'), idle()),
  turns: way('A runs, then B catches', go('run'), go('catch', 'after')),
  turnsBack: way('B beats, then A catches', go('catch', 'after'), go('beat')),
  both: way('both on one frame, A catches, B runs', go('catch'), go('run')),
  late10: way('B ten frames late, both catch', go('catch'), go('catch', 1)),
  late60: way('B sixty frames late, A beats, B catches', go('beat'), go('catch', 5)),
  menu: way('A catches with B in the menu, then B catches', go('catch'), go('catch', 'after', { menu: true })),
  lost: way('A loses, then B catches', go('lose'), go('catch', 'after'), { weaken: 0 }),
  lostBoth: way('both lose at once', go('lose'), go('lose'), { weaken: 'both' }),
  cut: way('A catches, B is cut off and back, then B catches', go('catch'), go('catch', 'after'), { cut: true }),
  reopen: way('A catches, both save, close and Continue', go('catch'), idle(), { reopen: true }),
};

// stays: the game whose own map does not take the Pokemon away once caught (Radical Red dropped the Power Plant's resume script)
export const THINGS = [
  { id: 'snorlax-12', leg: 'home', map: 'Route12', lid: 5, ways: ['turns', 'both', 'menu', 'reopen'] },
  { id: 'snorlax-16', leg: 'home', map: 'Route16', lid: 10, ways: ['turnsBack', 'late10', 'lost'] },
  { id: 'zapdos', leg: 'home', map: 'PowerPlant', lid: 6, ways: ['turns', 'late60', 'cut'] },
  { id: 'articuno', leg: 'home', map: 'SeafoamIslands_B4F', lid: 3, ways: ['alone', 'turnsBack', 'lostBoth'] },
  { id: 'moltres', leg: 'home', map: 'MtEmber_Summit', lid: 1, ways: ['both', 'menu'] },
  { id: 'mewtwo', leg: 'home', map: 'CeruleanCave_B1F', lid: 3, ways: ['lost', 'late10', 'reopen'] },
  { id: 'electrode-7', leg: 'home', map: 'PowerPlant', lid: 7, ways: ['turns', 'both'], stays: 'rr41' },
  { id: 'voltorb-8', leg: 'home', map: 'PowerPlant', lid: 8, ways: ['late60', 'menu'], stays: 'rr41' },
];
