// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-catch-drop: B's Ball catches a wild Pokemon of a pair battle and B's connection is lost around the battle's end.
// The game that runs the battle (A) keeps none of it, so B's must not take the battle as cancelled: the Pokemon would be nobody's.
// (1) A's party message is lost on its way to B. (2) What reaches B stops once B has given the nickname, so B never gets the end.
// (3) A throws, and B is lost while A is at the nickname: A's catch stands too.
// After the cut B comes back by itself. The Pokemon must be in the thrower's team, once, and never in the other's.
// (2) and (3) are played with Soul Link and first encounter on: the thrower's area is spent, not failed, and nobody is buried.
// Invented memory setup, as wild-pair-catch-free. Single sections: COOP_WCD=1,2,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, inOverworld, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, SPECIES, fn } from '../lib/addr.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, CAUGHT } from './wild-pair-battle.mjs';
import { balls, setHp, menuOf, armBall, SHORT } from './wild-pair-catch-one-rule.mjs';
import { msgAny } from '../lib/msg.mjs';
import { throwAt, otherTrainer } from './wild-pair-catch-free.mjs';
import { rule, state, areas, section, fmt } from './soul-link-pair-catch.mjs';

const NAMING = fn('CB2_NamingScreen');
export const title = 'a partner who caught a wild Pokémon and drops at the battle\'s end keeps it';
export const unlocked = true;

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; }
  const want = (n) => !process.env.COOP_WCD || process.env.COOP_WCD.split(',').includes(String(n));
  const mv = [[GROWL, 40], [TACKLE, 35]];
  for (const n of [1, 2, 3]) {
    if (!want(n)) continue;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      const e = n === 3 ? d.A : d.B, o = n === 3 ? d.B : d.A, thrower = n === 3 ? 'A' : 'B';
      await otherTrainer(d.B);
      await givePokemon(d.A, strong(SPECIES.TREECKO, mv));
      await givePokemon(d.B, strong(SPECIES.MUDKIP, mv));
      await balls(e, 1);
      await armBall(d);
      if (n > 1) { await rule(d, 'soul_link', true); await rule(d, 'first_encounter', true); }
      await bothToRoute101(d, d.A);
      const sec = await section(d.A);
      const legs = await encounter(d, d.A), turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) A's encounter: wild pair battle (precondition)`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      await setHp(d.A, 1, 999); await setHp(d.A, 3, 999);
      let th;
      if (n === 3) {
        th = await throwAt(d, d.A, 0, SHORT ? 1 : 3);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await chooseMove(d, d.B, 2, 0);
      } else {
        await chooseMove(d, d.A, 0, 0);
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        th = await throwAt(d, d.B, 2, SHORT ? 3 : 1);
      }
      if (n === 1) d.net.trap(d.A, 'up', /"pm"/);
      let named = false;
      for (let i = 0; i < 300 && !named; i++) {
        if ((await e.r32(A.gMain + 4)) === NAMING) { named = true; break; }
        await tap(d, e, KEY.A, 30);
      }
      await d.step(120);
      let out = -1; // the frames until A is back on the map
      if (n < 3) {
        // until the screen closes: Radical Red's fades in for longer and misses the first presses
        for (let i = 0; i < 10 && (await d.B.r32(A.gMain + 4)) === NAMING; i++) { await tap(d, d.B, KEY.A, 30); await tap(d, d.B, KEY.START, 30); await tap(d, d.B, KEY.A, 60); }
        if (n === 2) d.net.blackhole(d.B, 'down');
        for (let i = 0; i < 1200 && out < 0; i += 5) { await d.step(5); if (await inOverworld(d.A)) out = i; }
      }
      const at = [await pairState(d.A), await pairState(d.B)], from = e.logs.length;
      d.net.cut(d.B);
      let done = -1;
      for (let i = 0; i < 200 && done < 0; i++) {
        const free = [await inOverworld(d.A), await inOverworld(d.B)];
        if (free[0] && free[1] && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') { done = i; break; }
        if (!(await inOverworld(e))) { await tap(d, e, KEY.A, 10); await tap(d, e, KEY.START, 10); } else await d.step(20);
      }
      const back = await d.until(() => d.B.lua('return tostring(coop.client.in_room and coop.client.partner_present)').then((v) => v === 'true'), { max: 2400 });
      await d.step(300);
      const c = [await e.r8(PLAYER_PARTY_COUNT), await o.r8(PLAYER_PARTY_COUNT)], r = await last(e);
      t.check(`(${n}) ${thrower} caught it and the cut comes at the battle's end (precondition)`, th.ok && named && (n === 3 ? at[0] === 'battle' : out >= 0),
        `throw ${JSON.stringify(th)}; named ${named}; A out after ${out} frames; at the cut A ${at[0]}, B ${at[1]}`);
      t.check(`(${n}) both are free and B is back`, done >= 0 && back >= 0, `${done}; back ${back}; ${done < 0 ? await d.diag() : ''}`);
      t.check(`(${n}) the caught one is ${thrower}'s, once, and the Ball is spent`, c[0] === 2 && c[1] === 1 && r === CAUGHT && (PLACE.ball?.free || (await balls(e)) === 0),
        `teams: thrower ${c[0]}, other ${c[1]}; result ${r}; aborted ${await last(e, 'aborted')}; Balls ${await balls(e)}`);
      if (n > 1) {
        const s = await state(e), so = await state(o), ar = [await areas(e, sec), await areas(o, sec)];
        t.check(`(${n}) Soul Link: ${thrower}'s area is spent and not failed, the other's not failed, and nobody is buried`,
          ar[0] === 'true false' && ar[1].endsWith(' false') && [...s, ...so].every((m) => !m.marked && m.hp > 0),
          `thrower ${ar[0]} [${fmt(s)}]; other ${ar[1]} [${fmt(so)}]`);
      }
      const said = e.logs.slice(from).find((l) => msgAny(['note.pair_cancelled', 'note.pair_cancelled_lost', 'note.pair_cancelled_silent']).test(l));
      t.check(`(${n}) ${thrower} is not told that the battle was cancelled`, !said, `${said}`);
    } finally { await d.close(); }
  }
}
