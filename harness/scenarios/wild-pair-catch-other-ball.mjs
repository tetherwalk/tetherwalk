// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-catch-other-ball: with both wild Pokémon standing, a Ball whose item id is past FireRed's twelve (PLACE.bag.otherBall:
// Radical Red's Quick Ball) asks for its target like any other, instead of going straight at the one in front. (1) B changes the
// target to the left one, steps back with B (the Ball is still in the bag), throws again at the left one and it is the left one that is
// caught, for B; the same with A at the right one. Only a game with such a Ball has something to check.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), 1 Ball in the thrower's bag, and in
// the game that runs the battle (A) the target asleep with 1 HP of 999 and the other with 999.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, givePokemon, partyMon, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, slotOf, CAUGHT } from './wild-pair-battle.mjs';
import { balls, throwBall, setHp, nickAndFinish, menuOf, useBall } from './wild-pair-catch-one-rule.mjs';
import { throwAt, ballT, monInfo } from './wild-pair-catch-free.mjs';

export const title = 'catches: a Ball past the first twelve ids asks for its target too, and catches the one chosen';
const OTHER = PLACE.bag?.otherBall;
export const skip = () => (OTHER ? null : 'every Ball of this game is one of the first twelve items');

export default async function (t, states) {
  const mv = [[GROWL, 40], [TACKLE, 35]];
  for (const [n, thr, target] of [[1, 'B', 1], [2, 'A', 3]]) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      useBall(OTHER);
      await d.connect();
      const e = d[thr], o = thr === 'A' ? d.B : d.A, b = thr === 'A' ? 0 : 2, front = b ^ 1;
      await givePokemon(d.A, strong(SPECIES.TREECKO, mv));
      await givePokemon(d.B, strong(SPECIES.MUDKIP, mv));
      await balls(e, 1);
      t.note(`invented setup: A with a Treecko and B with a Mudkip, level 50; 1 Ball (item ${OTHER}) in ${thr}'s bag; the target asleep with 1 HP of 999, the other with 999`);
      await bothToRoute101(d, d.A);
      const legs = await encounter(d, d.A), turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) wild pair battle`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      await setHp(d.A, target, 1); await setHp(d.A, target ^ 2, 999);
      // 1 HP out of 999 and asleep: with a Quick Ball's first turn even a species of catch rate 45 is caught for certain
      const bm = A.gBattleMons + target * BM.bytes;
      await d.A.w16(bm + BM.maxHp, 999); await d.A.w32(bm + BM.status1, 3);
      const before = await monInfo(d.A, A.gEnemyParty + (await slotOf(d.A, target)) * MON.bytes);
      if (thr === 'B') { await chooseMove(d, d.A, 0, 0); await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 }); }
      // the question opens, and B steps back out of it
      await throwBall(d, e, b);
      const asked = await d.until(async () => (await ballT(e)) !== 0, { max: 600 }), first = await ballT(e);
      t.check(`(${n}) ${thr}'s Ball asks for a target, the one in front first`, asked >= 0 && first === front, `asked after ${asked} frames, target ${first}`);
      if (asked >= 0) {
        await tap(d, e, KEY.B, 60);
        const back = await d.until(() => menuOf(e, b), { max: 1800 }), q = await balls(e);
        t.check(`(${n}) B steps back: the action menu again and the Ball still in the bag`, back >= 0 && q === 1 && (await ballT(e)) === 0, `menu ${back}, Balls ${q}`);
        const th = await throwAt(d, e, b, target);
        t.check(`(${n}) thrown at battler ${target}`, th.ok && th.first === front && th.chosen === target, JSON.stringify(th));
      }
      if (thr === 'A') { await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 }); await chooseMove(d, d.B, 2, 0); }
      const fin = await nickAndFinish(d, e);
      const r = [await last(d.A), await last(d.B)], q = await balls(e), nE = await e.r8(PLAYER_PARTY_COUNT);
      const got = nE === 2 ? await partyMon(e, 1) : null;
      t.check(`(${n}) ${thr} catches the chosen one (both "caught"); the Ball leaves the bag; the other player has nothing new`,
        r[0] === CAUGHT && r[1] === CAUGHT && q === 0 && got && got.pid === parseInt(before.pid, 16) && (await o.r8(PLAYER_PARTY_COUNT)) === 1,
        `result A ${r[0]}, B ${r[1]}; Balls ${q}; team ${nE}; caught ${got?.pid?.toString(16)} (chosen ${before.pid}); ${JSON.stringify(fin)}`);
    } finally { useBall(); await d.close(); }
  }
}
