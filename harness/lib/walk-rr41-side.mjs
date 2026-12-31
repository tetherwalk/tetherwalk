// SPDX-License-Identifier: GPL-3.0-or-later

// Radical Red's own things off the main line, as legs the branching walk plays step by step (walk-steps.mjs with
// WALK_AFTER=<leg of the main line>, the states they start from). No line of the walk itself includes them.
import { stepLeg, talk } from './walk-field.mjs';

const DAYCARE_DONE = 0x104c, MAGIKARP_BOUGHT = 0x98e;

export const rr41Side = () => [
  // a battle asked for, then an Eevee as the gift
  stepLeg('side-daycare', 'the Day Care breeder: a battle asked for, then an Eevee', [talk('Route5_PokemonDayCare', 2, (s) => s.has(DAYCARE_DONE), { fights: true })], {}),
  // a Pokemon bought (walk after `fighter`, which heals there)
  stepLeg('side-magikarp', 'a Magikarp bought at the Route 4 Center', [talk('Route4_PokemonCenter_1F', 2, (s) => s.has(MAGIKARP_BOUGHT))], {}),
];
