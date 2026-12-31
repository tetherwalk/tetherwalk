// SPDX-License-Identifier: GPL-3.0-or-later

// mega-evolution-each-player-pair-battle: in a pair battle each of the two players has one Mega Evolution per battle, whichever turn the
// other uses theirs. CFRU keeps one mark per battler and, on one trainer's side, a mark of either battler closes both; in its own
// battle beside a partner each trainer keeps theirs. The check that offers the Mega Evolution in the move menu tests the partner battle's
// flag only, not the link multi battle's, so the second player was never offered it once the first had used theirs (in the same turn
// both evolved: both menus were built before either mark). The stub's mega_used runs that check as the partner battle's.
// Two battles, one per order. Turn 1: one player evolves. Turn 2: both ask; only the other may. Turn 3: the first player sends out a second
// Pokémon that could evolve; turn 4: it asks and is not offered it.
// Runs where the game has Mega Evolution (PLACE.mega) and the move request's flag is located; anywhere else it SKIPs.
// Invented memory setup: level 50 leads holding their stone, everybody only with Growl.
import { Duo } from '../lib/duo.mjs';
import { givePokemon } from '../lib/game.mjs';
import { K, PLACE } from '../lib/addr.mjs';
import { strong, startBattle, enemyMoves, waitTurn, chooseMove, chooseSwitch, both, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { chooseMega } from './mega-evolution-pair-battle.mjs';

export const title = 'each player of a pair battle has one Mega Evolution, in any turn and any order';
export const unlocked = true;
export function skip() {
  if (!PLACE.mega || K.CFRU_CMS_MEGA === undefined) return 'needs a game whose battle engine has Mega Evolution (PLACE.mega)';
  return undefined;
}

async function battle(t, states, first) {
  const M = PLACE.mega, order = first === 'A' ? 'A then B' : 'B then A';
  const second = first === 'A' ? 'B' : 'A', at = { A: 0, B: 2 };
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mon = (extra) => strong(M.species, [[GROWL, 40], [TACKLE, 35]], { item: M.item, ...extra });
    // the first player brings a second one that could evolve
    for (const slot of [0, 1]) await givePokemon(d[first], mon({ slot, count: 2 }));
    await givePokemon(d[second], mon());
    // While the opponents' AI thinks, the host's party shows for a few frames a Mega Evolution nobody used: looked at again, up to 40 frames
    const seen = async (a, b) => {
      const want = [a, b];
      for (let k = 0; ; k++) {
        const f = await both(d), ok = f[0] === f[1] && f[0].split(' ').every((x, i) => Number(x.split(':')[1]) === want[i]);
        if (ok || k === 5) return { ok, text: `field A ${f[0]}, B ${f[1]}` };
        await d.step(8);
      }
    };
    const as = (x, y) => (first === 'A' ? [x, y] : [y, x]); // the first player's and the second's species, by place
    const ask = async () => { const r = {}; for (const n of ['A', 'B']) r[n] = await chooseMega(d, d[n], at[n], 0); return r; };

    const ok = await startBattle(d);
    await enemyMoves(d, GROWL);
    const f0 = await seen(M.species, M.species);
    t.check(`${order}: in the battle, each with a ${M.names}`, ok && f0.ok, f0.text);

    let offered;
    for (const n of ['A', 'B']) {
      if (n === first) offered = await chooseMega(d, d[n], at[n], 0); else await chooseMove(d, d[n], at[n], 0);
    }
    await waitTurn(d, { fresh: true });
    const f1 = await seen(...as(M.into, M.species));
    t.check(`${order}: turn 1, ${first} evolves, on both screens`, offered === true && f1.ok, `offered ${offered}; ${f1.text}`);

    await enemyMoves(d, GROWL);
    const o2 = await ask();
    await waitTurn(d, { fresh: true });
    const f2 = await seen(M.into, M.into);
    t.check(`${order}: turn 2, ${second} is offered theirs and ${first} no other`, o2[second] === true && o2[first] === false, JSON.stringify(o2));
    t.check(`${order}: turn 2, ${second} evolves too, on both screens`, f2.ok, f2.text);
    if (!f2.ok) return;

    await enemyMoves(d, GROWL);
    let sent;
    for (const n of ['A', 'B']) {
      if (n === first) sent = await chooseSwitch(d, d[n], at[n], M.species); else await chooseMove(d, d[n], at[n], 0);
    }
    await waitTurn(d, { fresh: true });
    const f3 = await seen(...as(M.species, M.into));
    t.check(`${order}: turn 3, ${first} sends out a second ${M.names}`, sent.found && f3.ok, `menu ${JSON.stringify(sent)}; ${f3.text}`);

    await enemyMoves(d, GROWL);
    const o4 = await ask();
    await waitTurn(d, { fresh: true });
    const f4 = await seen(...as(M.species, M.into));
    t.check(`${order}: turn 4, nobody is offered a second one and nobody evolves`, o4.A === false && o4.B === false && f4.ok, `${JSON.stringify(o4)}; ${f4.text}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await battle(t, states, 'A');
  await battle(t, states, 'B');
}
