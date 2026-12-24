// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-idle: in a pair battle A chooses and B does not. A is told after 60 s who it is waiting for, and again every
// 60 s; B, whose choice it is, is told nothing, and nothing moves on its own. B then chooses and the battle goes on to the end.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon).
import { Duo } from '../lib/duo.mjs';
import { givePokemon, inOverworld } from '../lib/game.mjs';
import { startBattle, chooseMove, actionMenu, enemyMoves, fightToEnd, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { last } from './wild-pair-battle.mjs';
import { msgFmt, playerName } from '../lib/msg.mjs';
import { PLACE } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'pair battle with a partner who does not choose: the one who waits is told every 60 s';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[PLACE.harmlessMove ?? GROWL, 40], [PLACE.finishMove ?? TACKLE, 35]];
    await givePokemon(d.A, strong(PLACE.evolve.from, mv));
    await givePokemon(d.B, strong(PLACE.evolveB.from, mv));
    t.check('the route trainer starts a pair battle with its turn menu', await startBattle(d), '');
    await enemyMoves(d, PLACE.harmlessMove ?? GROWL);
    const from = [d.A.logs.length, d.B.logs.length];
    const text = [msgFmt('note.wait_partner', playerName(2)), msgFmt('note.wait_partner', playerName(1))];
    const said = () => [d.A, d.B].map((e, i) => e.logs.slice(from[i]).filter((l) => l.includes(text[i])).length);
    await chooseMove(d, d.A, 0, 1);
    await d.step(3000);
    const early = said();
    await d.step(900);
    const first = said();
    await d.step(3600);
    const second = said();
    t.check('A, waiting on B, is told after 60 s and again 60 s later, not before', `${early} ${first} ${second}` === '0,0 1,0 2,0',
      `A,B notices: ${early} -> ${first} -> ${second}`);
    t.check('B is still at its own action menu: nothing chose for it', await actionMenu(d.B, 2), '');
    await chooseMove(d, d.B, 2, 1);
    const n = await fightToEnd(d, { max: 3000 });
    const res = [await last(d.A), await last(d.B)];
    t.check('once B chooses the battle goes on; both win and are back in the world',
      res[0] === '1' && res[1] === '1' && (await inOverworld(d.A)) && (await inOverworld(d.B)), `result ${res} after ${n} presses`);
    t.check('B was never told to wait in the whole battle', said()[1] === 0, `A,B notices: ${said()}`);
  } finally { await d.close(); }
}
