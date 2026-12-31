// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-foe-out: Pokémon that faint in the same turn when one of them has no replacement. The one with nobody left keeps its
// side of the field empty and every other one is replaced by the Pokémon that was chosen, the same in both games.
// (1) An opponent's last Pokémon and B's lead: B's reserve comes out. (2) A's last Pokémon and an opponent's with a reserve: the
// opponent's reserve comes out and B fights on. (3) An opponent's last, B's lead and the other opponent's lead: both reserves
// come out. (4) As (2), with the other opponent's side already empty. (5) An opponent's last and the other
// opponent's: the reserve comes out in that same turn and no empty Pokémon stands in the first one's place.
// Radical Red's fainted-mon script fetched the wrong battler here (pool_defer in patches/coop_pair_battle.h): (1) left B's
// battler on party slot 29 and the shared party with repeated Pokémon, (2), (4) and (5) the opponent's,
// and the side with nobody left came back as an empty Pokémon (species 0) that could be hit.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon); in the master, the Pokémon that must
// faint at 1 HP and poisoned, the opponents only with Growl, and the reserves of the opponent that must have none at 0 HP.
// Single sections: COOP_FOEOUT=1,3
import { Duo } from '../lib/duo.mjs';
import { A, givePokemon, BM, MON } from '../lib/game.mjs';
import { fn, PLACE, SPECIES } from '../lib/addr.mjs';
import { ABSENT, GROWL, TACKLE, strong, startBattle, waitTurn, enemyMoves, chooseMove, pickInMenu, turnSelect, both, party, last, fightToEnd, speciesAt } from './pair-battle-switches.mjs';

export const title = 'Pokémon that faint together when one has no replacement: the others are replaced and the empty side stays empty';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

const CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu');
const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES;
const POISON = 8;
const foeHp = (d, i) => d.A.r16(A.gEnemyParty + i * MON.bytes + MON.hp);
// "slot:species:HP" of every battler in the master, and the empty sides
async function foes(d) {
  const x = await d.A.rr(A.gBattlerPartyIndexes, 8), m = await d.A.rr(A.gBattleMons, BM.bytes * 4);
  return [1, 3].map((b) => ({ slot: x.readUInt16LE(b * 2), species: m.readUInt16LE(b * BM.bytes + BM.species), hp: m.readUInt16LE(b * BM.bytes + BM.hp) }));
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  if (PLACE.poolWhy) { t.note(`not on this game yet: ${PLACE.poolWhy}`); return; }
  const want = (n) => !process.env.COOP_FOEOUT || process.env.COOP_FOEOUT.split(',').includes(String(n));

  // down: the battlers that faint this turn; out: the one of them with no replacement; gone: an opponent emptied the turn before
  const leg = async (n, what, { down, out, gone = null }) => {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[GROWL, 40], [TACKLE, 35]], lone = out === 0;
      await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: lone ? 1 : 2 }));
      if (!lone) await givePokemon(d.A, strong(GROVYLE, mv, { slot: 1, count: 2 }));
      await givePokemon(d.B, strong(MUDKIP, mv, { slot: 0, count: 2 })); await givePokemon(d.B, strong(MARSHTOMP, mv, { slot: 1, count: 2 }));
      const wantA = await party(d.A), wantB = await party(d.B);
      const began = await startBattle(d);
      const lead = await foes(d);
      // battler b's half of the opponents' party: the one its lead comes from (FireRed gives battler 1 slots 3-5)
      const half = (b) => (lead[b >> 1].slot < 3 ? [0, 1, 2] : [3, 4, 5]);
      await enemyMoves(d, GROWL);
      const faint = async (b) => {
        await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
        await d.A.w32(A.gBattleMons + b * BM.bytes + BM.status1, POISON);
      };
      for (const b of [1, 3]) for (const i of half(b)) {
        if ((out === b || gone === b) && i !== lead[b >> 1].slot) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 0);
      }
      const spare = [];
      for (const b of [1, 3]) { let k = 0; for (const i of half(b)) if (i !== lead[b >> 1].slot && (await foeHp(d, i)) > 0) k++; spare.push(k); }
      let emptied = true;
      if (gone !== null) {
        await faint(gone);
        await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
        emptied = (await waitTurn(d, { fresh: true, max: 4 * 3600 })) && ((await d.A.r8(ABSENT)) & (1 << gone)) !== 0;
        await enemyMoves(d, GROWL);
      }
      for (const b of down) await faint(b);
      t.note(`(${n}) ${what}: battlers ${down.join(', ')} at 1 HP and poisoned, ${out} with no replacement; the opponents' reserves ${spare.join(' and ')}`);
      const setup = began && emptied && [1, 3].every((b) => !down.includes(b) || (b === out ? spare[b >> 1] === 0 : spare[b >> 1] > 0));
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);

      // until the next turn's selection: B chooses its reserve when its party screen opens
      let menuB = 0, menuA = false, pick = null, next = false, left = false;
      for (let i = 0; i < 1500 && !next; i++) {
        if ((await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU) menuA = true;
        if ((await d.B.r32(A.gMain + 4)) === CB2_PARTY_MENU) { if (++menuB > 2) break; pick = await pickInMenu(d, d.B, MARSHTOMP); }
        const sel = await turnSelect(d);
        if (!sel) left = true;
        next = left && sel;
        await d.step(20);
      }
      await d.step(90);
      const f = await both(d), foe = await foes(d), absent = await d.A.r8(ABSENT);
      const slots = []; for (const e of [d.A, d.B]) { const s = []; for (let i = 0; i < 6; i++) s.push(await speciesAt(e, i)); slots.push(s.join(',')); }
      const got = `field A ${f[0]}, B ${f[1]}; opponents ${foe.map((x) => `${x.slot}:${x.species}:${x.hp}`).join(' ')}; empty sides ${absent}; party A ${slots[0]}, B ${slots[1]}`;
      t.check(`(${n}) ${what}: the next turn comes`, setup && next, `${setup ? '' : 'SETUP MISSING; '}${got}${next ? '' : '; ' + await d.diag()}`);
      const bSlot = down.includes(2) ? `4:${MARSHTOMP}` : `3:${MUDKIP}`;
      t.check(`(${n}) B's side has the right Pokémon in both games${down.includes(2) ? ', chosen once' : ''}, and A is asked nothing`,
        f[0].endsWith(` ${bSlot}`) && f[1].endsWith(` ${bSlot}`) && menuB === (down.includes(2) ? 1 : 0) && !menuA, `B's screens ${menuB} ${JSON.stringify(pick)}, A's ${menuA}; ${got}`);
      const foesOk = [1, 3].every((b) => { const x = foe[b >> 1], l = lead[b >> 1];
        return b === out || b === gone ? (absent & (1 << b)) !== 0
          : (absent & (1 << b)) === 0 && x.hp > 0 && x.species > 0 && half(b).includes(x.slot) && (down.includes(b) ? x.slot !== l.slot : x.slot === l.slot); });
      t.check(`(${n}) the side with nobody left is empty and every other opponent stands`, foesOk && ((absent & 1) !== 0) === lone && (absent & 4) === 0, got);
      if (!next) return;
      for (let i = 0; i < 6; i++) if ((await foeHp(d, i)) > 0) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
      for (const b of [1, 3]) if (foe[b >> 1].hp > 0) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
      const presses = await fightToEnd(d, { max: PLACE.fightMax ?? 1500, each: () => enemyMoves(d, GROWL) });
      const rA = await last(d.A), rB = await last(d.B), pA = await party(d.A), pB = await party(d.B);
      t.check(`(${n}) they win in both and each one goes back with their Pokémon`, rA === '1' && rB === '1' && pA === wantA && pB === wantB,
        `result A ${rA}, B ${rB} (${presses} presses); teams A ${pA}, B ${pB}`);
    } finally { await d.close(); }
  };

  if (want(1)) await leg(1, 'an opponent\'s last Pokémon and B\'s lead faint together', { down: [1, 2], out: 1 });
  if (want(2)) await leg(2, 'A\'s last Pokémon and an opponent\'s with a reserve faint together', { down: [0, 3], out: 0 });
  if (want(3)) await leg(3, 'an opponent\'s last, B\'s lead and the other opponent\'s lead faint together', { down: [1, 2, 3], out: 1 });
  if (want(4)) await leg(4, 'A\'s last Pokémon and the only opponent left, with a reserve, faint together', { down: [0, 3], out: 0, gone: 1 });
  if (want(5)) await leg(5, 'an opponent\'s last Pokémon and the other opponent\'s, with a reserve, faint together', { down: [1, 3], out: 1 });
}
