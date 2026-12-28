// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-second-catch: the rule "second_catch" (off by default). One player catches one of the two wild Pokémon while the other one
// stands: the player who did not catch meets that one alone, in the game's own 1v1, and can catch it too.
// (1) B catches the one on the right: A meets the left one and catches it. (2) A catches the left one: B meets the right one and
// catches it. (3) The rule off: nothing follows the catch.
// Invented memory setup: each player's Pokémon (givePokemon), 1 Master Ball in each bag, 999 HP for both wild Pokémon in the battle.
// Single sections: COOP_P21=1,2,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, givePokemon, inOverworld, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { chooseMove, waitTurn, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, slotOf, enemyPid, DOUBLE, CAUGHT } from './wild-pair-battle.mjs';
import { balls, throwBall, setHp, nickAndFinish, menuOf, armBall } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';

export const title = 'second catch (a rule, off by default): the wild Pokémon a catch leaves standing is met alone by the other player';
export const unlocked = true;

const LINK = 0x2;
const hpAt = (e, slot) => e.r16(A.gEnemyParty + slot * MON.bytes + MON.hp);
const partyPid = (e, i) => e.r32(PLAYER_PARTY + i * MON.bytes);

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; }
  const want = (n) => !process.env.COOP_P21 || process.env.COOP_P21.split(',').includes(String(n));
  const mv = [[GROWL, 40], [TACKLE, 35]];
  for (const [n, thr, target, on] of [[1, 'B', 3, true], [2, 'A', 1, true], [3, 'B', 3, false]]) {
    if (!want(n)) continue;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const e = d[thr], o = thr === 'A' ? d.B : d.A;
      if (on) await d.A.lua('coop.client.pair.rules = { second_catch = true }'); // the host's rule counts in both games
      await givePokemon(d.A, strong(SPECIES.TREECKO, mv));
      await givePokemon(d.B, strong(SPECIES.MUDKIP, mv));
      await balls(d.A, 1); await balls(d.B, 1); await armBall(d);
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) wild pair battle in both`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      await setHp(d.A, 1, 999); await setHp(d.A, 3, 999);
      const rest = await slotOf(d.A, target ^ 2), pid = await enemyPid(d.A, rest), hp = await hpAt(d.A, rest);
      const caughtPid = await enemyPid(d.A, await slotOf(d.A, target));
      if (thr === 'B') {
        await chooseMove(d, d.A, 0, 0);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await throwAt(d, d.B, 2, target);
      } else {
        await throwAt(d, d.A, 0, target);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await chooseMove(d, d.B, 2, 0);
      }
      await nickAndFinish(d, e);
      const got = (await e.r8(PLAYER_PARTY_COUNT)) === 2 && (await partyPid(e, 1)) === caughtPid;
      t.check(`(${n}) ${thr} catches one of the two`, (await last(d.A)) === CAUGHT && (await last(d.B)) === CAUGHT && got, `A ${await last(d.A)}, B ${await last(d.B)}`);
      // alone, the game's "Wild ... appeared!" waits for A at the end of its page (in a battle over the cable it does not)
      let met = -1;
      for (let used = 0; used <= (on ? 1800 : 1200) && met < 0; used += 18) {
        if (await menuOf(o, 0)) { met = used; break; }
        if (on && ((await o.r32(A.gMain + 4)) & ~1) === A.BattleMainCB2) await o.keys(KEY.A);
        await d.step(4); await o.keys(0); await d.step(14);
      }
      if (!on) {
        t.check(`(${n}) the rule off: nothing follows`, met < 0 && (await inOverworld(o)) && (await o.r8(PLAYER_PARTY_COUNT)) === 1, `${met}`);
        continue;
      }
      const flags = await o.r32(A.gBattleTypeFlags), oPid = await enemyPid(o, 0), oHp = await hpAt(o, 0);
      t.check(`(${n}) the other player meets the one left, alone, as the battle left it`,
        met >= 0 && (flags & (DOUBLE | LINK)) === 0 && oPid === pid && oHp === hp && (await inOverworld(e)),
        `${met} frames; flags ${flags.toString(16)}; ${oPid.toString(16)} (${pid.toString(16)}); HP ${oHp} (${hp})`);
      await throwBall(d, o, 0);
      await nickAndFinish(d, o);
      t.check(`(${n}) and catches it too: one each, both back in the world`,
        (await o.r8(PLAYER_PARTY_COUNT)) === 2 && (await partyPid(o, 1)) === pid && (await e.r8(PLAYER_PARTY_COUNT)) === 2
          && (await inOverworld(d.A)) && (await inOverworld(d.B)),
        `parties ${await d.A.r8(PLAYER_PARTY_COUNT)}, ${await d.B.r8(PLAYER_PARTY_COUNT)}; ${await d.diag()}`);
    } finally { await d.close(); }
  }
}
