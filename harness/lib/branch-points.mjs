// SPDX-License-Identifier: GPL-3.0-or-later

// Every point with more than one way, new game to the first badge (FireRed). Maps by name, people by the map's local id,
// signs and triggers by tile: no address, no game text.
// A point: { id, from: the walk's leg that follows the state it starts from, leg?: a leg of the walk played in other ways,
// or map + lid | at: [x, y] (talked to) | step: [x, y] (walked onto), ways: [{ name, ...how }] }. The first way is the point's
// reference. A way: who ('A' | 'B' | 'AB' one after the other | 'both' at once), answer ('yes' | 'no' | 'noyes'),
// exit ('B': back out of a list), lose ('A' | 'B' | 'AB': the first trainer battle, by status moves), mate ('away' | 'menu' |
// 'grind'), first ('A' | 'B' | 'both', for a leg), rejoin (the guest's link cut right after), expect (legitimate differences).
const ways = (...list) => list.map((w) => (typeof w === 'string' ? { name: w } : w));
const LOSS = ['money', 'bag', 'party'];
const losses = () => ways(
  'won',
  { name: 'A lost', lose: 'A', expect: LOSS },
  { name: 'B lost', lose: 'B', expect: LOSS },
  { name: 'both lost', lose: 'AB', expect: LOSS },
);
// (ways that cannot hide each other go together: the cut comes after the play, and its failure says so)
const talkers = () => ways(
  { name: 'A talks', who: 'A' }, { name: 'B talks, then cut off', who: 'B', rejoin: true },
  { name: 'both, one after the other', who: 'AB' }, { name: 'both at once', who: 'both' },
  { name: 'A talks, B elsewhere', who: 'A', mate: 'away' }, { name: 'B talks, A in the menu', who: 'B', mate: 'menu' },
);
const asked = () => ways(
  { name: 'A yes', who: 'A', answer: 'yes' }, { name: 'A no', who: 'A', answer: 'no', expect: ['bag', 'money', 'story'] },
  { name: 'B yes', who: 'B', answer: 'yes' }, { name: 'B no', who: 'B', answer: 'no', expect: ['bag', 'money', 'story'] },
);

export const POINTS = [
  { id: 'starter', kind: 'gift-choice', full: true, from: 'starters', leg: 'starters', ways: ways(
    'as they come', { name: 'A takes first', first: 'A' }, { name: 'B takes first', first: 'B' }, { name: 'both at once', first: 'both' },
    { name: 'no, then yes', answer: 'noyes' }, { name: 'then B cut off', rejoin: true }) },
  { id: 'rival-lab', kind: 'scene-battle', full: true, from: 'rival', leg: 'rival', ways: [...losses(), { name: 'won, then B cut off', rejoin: true }] },
  { id: 'parcel', kind: 'scene-arrival', full: true, from: 'parcel', leg: 'parcel', ways: ways('together', { name: 'B stays in Pallet', mate: 'away' }) },
  { id: 'pokedex', kind: 'scene-talk', full: true, from: 'pokedex', leg: 'pokedex', ways: ways('A hands it in', { name: 'then B cut off', rejoin: true }) },
  { id: 'forest', kind: 'trainer-sight', full: true, from: 'forest', leg: 'forest', ways: losses() },
  { id: 'brock', kind: 'gym-leader', full: true, from: 'gym', leg: 'gym', ways: [...losses(), { name: 'won, then B cut off', rejoin: true }] },
  { id: 'route1-potion', kind: 'gift', from: 'parcel', map: 'Route1', lid: 1, ways: talkers() },
  { id: 'daisy-map', kind: 'gift', from: 'train', map: 'PalletTown_RivalsHouse', lid: 1, ways: talkers() },
  { id: 'mom', kind: 'heal', from: 'parcel', map: 'PalletTown_PlayersHouse_1F', lid: 1, ways: talkers() },
  { id: 'nurse', kind: 'yesno', from: 'train', map: 'ViridianCity_PokemonCenter_1F', lid: 1, ways: asked() },
  { id: 'school-notebook', kind: 'yesno', from: 'train', map: 'ViridianCity_School', at: [4, 4], ways: asked() },
  { id: 'school-board', kind: 'list', from: 'train', map: 'ViridianCity_School', at: [5, 1], ways: ways({ name: 'A closes it', who: 'A', exit: 'B' }, { name: 'B closes it', who: 'B', exit: 'B' }, { name: 'both', who: 'both', exit: 'B' }) },
  { id: 'viridian-kid', kind: 'yesno', from: 'train', map: 'ViridianCity', lid: 6, ways: asked() },
  { id: 'viridian-oldman', kind: 'yesno', from: 'train', map: 'ViridianCity', lid: 4, ways: asked() },
  { id: 'dream-eater', kind: 'yesno', from: 'train', map: 'ViridianCity', lid: 1, ways: asked() },
  { id: 'viridian-mart', kind: 'shop', from: 'train', map: 'ViridianCity_Mart', lid: 1, ways: ways({ name: 'A leaves', who: 'A', exit: 'B' }, { name: 'B leaves', who: 'B', exit: 'B' }, { name: 'both', who: 'both', exit: 'B' }) },
  { id: 'route22-rival', kind: 'tile-battle', full: true, from: 'forest', map: 'Route22', step: [33, 5], ways: losses() },
  { id: 'route22-guard', kind: 'turned-back', from: 'forest', map: 'Route22_NorthEntrance', step: [7, 2], ways: ways({ name: 'A tries', who: 'A' }, { name: 'B tries', who: 'B' }) },
  { id: 'forest-item', kind: 'item-ball', full: true, from: 'levels', map: 'ViridianForest', lid: 11, ways: talkers() },
  { id: 'museum-ticket', kind: 'yesno-pay', full: true, from: 'gym', map: 'PewterCity_Museum_1F', step: [13, 5], ways: asked() },
  { id: 'pewter-person-2', kind: 'yesno', from: 'gym', map: 'PewterCity', lid: 2, ways: asked() },
  { id: 'pewter-person-4', kind: 'yesno', from: 'gym', map: 'PewterCity', lid: 4, ways: asked() },
  { id: 'pewter-mart', kind: 'shop', from: 'gym', map: 'PewterCity_Mart', lid: 3, ways: ways({ name: 'A leaves', who: 'A', exit: 'B' }, { name: 'B leaves', who: 'B', exit: 'B' }) },
  { id: 'gym-guide', kind: 'yesno', from: 'gym', map: 'PewterCity_Gym', lid: 3, ways: asked() },
];
