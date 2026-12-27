// SPDX-License-Identifier: GPL-3.0-or-later

// trio-trade-app-closed: trio-trade-cut-reset with A's app closed between the two saves instead of a cut link. Its memory goes with it:
// what it knew of the trade comes back from the checkpoint folder (trades.json).
// Then the same with the app closed while that save is half written: the game's own save from before is the one that loads.
import { run } from './trio-trade-cut-reset.mjs';

export const title = "trio: an app closed between the saves after a trade and opened again: no Pokémon twice, none lost";
export const unlocked = true;

export default async function (t, states) {
  await run(t, states, { closed: true });
  await run(t, states, { closed: true, writing: 100 });
}
