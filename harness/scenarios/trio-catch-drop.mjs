// SPDX-License-Identifier: GPL-3.0-or-later

// trio-catch-drop: wild-pair-catch-drop with three players. A wild Pokémon of a pair battle is caught and somebody's connection is lost
// around the battle's end; the third player, on another map, is in the room all the time.
// (1) A and C fight, C throws and is lost once it has given the nickname. (2) B and C fight, B (who runs it) is lost there and C keeps
// its catch. (3) B and C fight and A, the host, who is not in the battle, is lost with the battle on: it changes nothing.
// Pass = the caught one is in the thrower's team, once, and in nobody else's; everybody is free and together again.
// Invented memory setup, as trio-wild-double-battle. Single sections: COOP_TCD=1,2,3
import { KEY } from '../lib/emu.mjs';
import { A as SYM, givePokemon, inOverworld, PLAYER_PARTY_COUNT, pos } from '../lib/game.mjs';
import { PLACE, SPECIES, fn } from '../lib/addr.mjs';
import { chooseMove, waitTurn, tap, pairState, strong } from './pair-battle-switches.mjs';
import { last, CAUGHT } from './wild-pair-battle.mjs';
import { balls, setHp, menuOf, armBall, SHORT } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';
import { start, toGrass, settle, pairOf, mv } from './trio-wild-double-battle.mjs';

const NAMING = fn('CB2_NamingScreen');
const together = async (e) => (await e.lua('return tostring(coop.client:_synced())')) === 'true';
export const title = 'trio: a caught wild Pokémon stays with who caught it when a connection dies at the battle\'s end';
export const unlocked = true;

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; }
  const want = (n) => !process.env.COOP_TCD || process.env.COOP_TCD.split(',').includes(String(n));
  // lo runs the battle (link id 0), hi throws; lost: whose connection dies; far: who is not in the battle
  const runs = [{ n: 1, lo: 'A', hi: 'C', far: 'B', lost: 'C' }, { n: 2, lo: 'B', hi: 'C', far: 'A', lost: 'B' }, { n: 3, lo: 'B', hi: 'C', far: 'A', lost: 'A' }];
  for (const { n, ...who } of runs) {
    if (!want(n)) continue;
    const d = await start(states.littleroot);
    try {
      const lo = d[who.lo], hi = d[who.hi], far = d[who.far], lost = d[who.lost], duo = pairOf(d, lo, hi);
      await givePokemon(lo, strong(SPECIES.TREECKO, mv));
      await givePokemon(hi, strong(SPECIES.MUDKIP, mv));
      await armBall(d);
      await toGrass(d, hi, -1); await toGrass(d, lo, 0);
      await settle(d);
      await balls(hi, 1);
      const before = await Promise.all(d.all.map((e) => e.r8(PLAYER_PARTY_COUNT)));
      const home = PLACE.grass.x;
      let legs = -1;
      for (let i = 0; i < 150 && legs < 0; i++) {
        const { x } = await pos(lo);
        await d.walk(lo, x > home ? 'LEFT' : x < home ? 'RIGHT' : i % 2 ? 'LEFT' : 'RIGHT', 4);
        if ((await pairState(lo)) !== 'nil' || !(await inOverworld(lo))) legs = i;
      }
      const turn = await waitTurn(duo, { max: 3 * 3600 });
      t.check(`(${n}) ${who.lo} and ${who.hi} in a wild pair battle, ${who.far} not in it (precondition)`,
        legs >= 0 && turn && (await pairState(hi)) === 'battle' && (await pairState(far)) === 'nil', turn ? '' : await d.diag());
      await setHp(lo, 1, 999); await setHp(lo, 3, 999);
      if (lost === far) d.net.cut(lost);
      await chooseMove(duo, lo, 0, 0);
      await d.until(() => menuOf(hi, 2), { max: 3 * 3600 });
      const th = await throwAt(duo, hi, 2, SHORT ? 3 : 1);
      let named = false;
      for (let i = 0; i < 300 && !named; i++) {
        if ((await hi.r32(SYM.gMain + 4)) === NAMING) named = true; else await tap(d, hi, KEY.A, 30);
      }
      await d.step(120);
      await tap(d, hi, KEY.A, 30); await tap(d, hi, KEY.START, 30); await tap(d, hi, KEY.A, 60);
      if (lost === hi) d.net.blackhole(hi, 'down');
      const at = [await pairState(lo), await pairState(hi)];
      if (lost === hi) await d.until(() => inOverworld(lo), { max: 1200 });
      if (lost !== far) d.net.cut(lost);
      let done = -1;
      for (let i = 0; i < 200 && done < 0; i++) {
        const free = [await inOverworld(lo), await inOverworld(hi)];
        if (free[0] && free[1] && (await pairState(lo)) === 'nil' && (await pairState(hi)) === 'nil') { done = i; break; }
        if (!free[1]) { await tap(d, hi, KEY.A, 10); await tap(d, hi, KEY.START, 10); } else await d.step(20);
      }
      const back = await d.until(async () => (await Promise.all(d.all.map(together))).every(Boolean), { max: 2400 });
      await d.step(300);
      const c = (await Promise.all(d.all.map((e) => e.r8(PLAYER_PARTY_COUNT)))).map((x, i) => x - before[i]);
      t.check(`(${n}) ${who.hi} caught it and the cut of ${who.lost} comes at the battle's end (precondition)`, th.ok && named, `throw ${JSON.stringify(th)}; named ${named}; at ${at}`);
      t.check(`(${n}) everybody is free and the three are together again`, done >= 0 && back >= 0, `${done}; back ${back}; ${done < 0 || back < 0 ? await d.diag() : ''}`);
      t.check(`(${n}) the caught one is ${who.hi}'s, once, and nobody else's`, c.join() === d.all.map((e) => (e === hi ? 1 : 0)).join() && (await last(hi)) === CAUGHT,
        `new in the teams A/B/C ${c}; result ${await last(hi)}; aborted ${await last(hi, 'aborted')}`);
    } finally { await d.close(); }
  }
}
