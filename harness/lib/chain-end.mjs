// SPDX-License-Identifier: GPL-3.0-or-later

// The end signal of the credits chain: "the pair reached the credits". One small function. Wired to the credits chain's API:
// FLAG_SYS_GAME_CLEAR, set per game by EnterHallOfFame() the moment the Hall of
// Fame barrier releases, so a set flag in both games means both players went through the barrier together.
//
// The game sets FLAG_SYS_GAME_CLEAR (0x82C) in the Hall of Fame callback (sethalloffame), before the credits roll, so a set flag in
// both games, on a game that did not have it before the stretch, is the end. `seenCb2` is the list of callback2 names the stretch
// went through (CB2_DoHallOfFameScreen / CB2_HallOfFame / CB2_Credits), when the caller sampled them.
import { rrFlag } from './boot.mjs';
import { flagId } from './chain.mjs';

export const FLAG_GAME_CLEAR = 0x82C;
// `game` (the story-lib record) names the game's own FLAG_SYS_GAME_CLEAR (Emerald's is 0x864); without it the FireRed-family id is used.
export async function creditsReached(d, { seenCb2 = [], game = null } = {}) {
  const id = game ? flagId(game, 'FLAG_SYS_GAME_CLEAR') : FLAG_GAME_CLEAR;
  const flags = [await rrFlag(d.A, id), await rrFlag(d.B, id)];
  const hof = seenCb2.some((n) => /HallOfFame|Credits/.test(n));
  return { reached: flags[0] === 1 && flags[1] === 1, flags, hof };
}
