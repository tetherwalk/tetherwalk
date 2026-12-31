// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-last-falls: the pair battle ends, in both games, when nobody is left on one side, whatever felled the last one.
// (1) A has nobody left; B's lead faints and its last Pokémon falls to the spikes as it comes in. (2) The mirror: B has nobody left and A's
// last one falls. (3) Both leads faint together and both last ones fall as they come in. (4) A has nobody left and B's only Pokémon
// falls to poison at the end of the turn. (5) The winning mirror: an opponent has nobody left and the other one's last Pokémon falls
// as it comes in (Radical Red: to Stealth Rock, because that one flies). (6) As (1) with Stealth Rock, only on the engine that has it.
// In Radical Red (1), (2), (5) and (6) went on with an empty side until both games waited for ever: faint_none (patches/games/frlg.c)
// took the fallen one out of the note that gives it its fainted-mon script, the only place where that engine asks whether anybody is left.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon); in the master, the layers on the ground, the
// Pokémon that must faint at 1 HP and poisoned, the last ones at 1 HP, the opponents only with Growl.
// Single legs: COOP_LAST=1,3. COOP_TRACE=1 prints every change of the master's script, outcome and HP.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, BM, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { fn, sym, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { ABSENT, GROWL, TACKLE, strong, startBattle, waitTurn, enemyMoves, chooseMove, pickInMenu, turnSelect, pairState, last, speciesAt, actionMenu } from './pair-battle-switches.mjs';

export const title = 'the last Pokémon of a side falls as it comes in: the pair battle ends in both games';
export const unlocked = true;

const CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu');
const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES;
const IP = sym('gBattlescriptCurrInstr'), OUTCOME = sym('gBattleOutcome'), SIDE = sym('gSideStatuses');
const POISON = 8, SPIKES = 0x10;

async function faint(d, b) {
  await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
  await d.A.w32(A.gBattleMons + b * BM.bytes + BM.status1, POISON);
}
// gSideTimers comes 6 bytes after gSideStatuses, 12 bytes a side with spikesAmount at +10. CFRU packs a side in 11 bytes, and in that
// +10 the spikes are the two low bits and Stealth Rock is bit 4 (its switch-in effects read them there)
const CFRU = REC.id === 'rr41';
async function hazard(d, side, rock) {
  await d.A.w16(SIDE + side * 2, (await d.A.r16(SIDE + side * 2)) | SPIKES);
  await d.A.w8(SIDE + 6 + side * (CFRU ? 11 : 12) + 10, rock ? 0x10 : 3);
}

export default async function (t, states) {
  const why = PLACE.pairWhy ?? PLACE.poolWhy;
  if (why) { t.note(`not on this game yet: ${why}`); return; }
  const want = (n) => !process.env.COOP_LAST || process.env.COOP_LAST.split(',').includes(String(n));

  // teamA, teamB: species, the lead first; gone: the battler emptied the turn before (null: none); down: who faints in the turn under
  // test; result: the outcome both games must reach; rock: Stealth Rock instead of spikes
  const leg = async (n, what, { teamA, teamB, gone, down, result, rock = false }) => {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[GROWL, 40], [TACKLE, 35]], foes = result === '1';
      for (const [e, team] of [[d.A, teamA], [d.B, teamB]]) for (const [slot, s] of team.entries()) await givePokemon(e, strong(s, mv, { slot, count: team.length }));
      let ready = await startBattle(d);
      await enemyMoves(d, GROWL);
      const lead = []; for (let b = 0; b < 4; b++) lead.push(await d.A.r16(A.gBattlerPartyIndexes + b * 2));
      const half = (b) => (lead[b] < 3 ? [0, 1, 2] : [3, 4, 5]), foeHp = (i) => A.gEnemyParty + i * MON.bytes + MON.hp;
      const act = async () => { for (const [e, b] of [[d.A, 0], [d.B, 2]]) if (!((await d.A.r8(ABSENT)) & (1 << b)) && (await d.until(() => actionMenu(e, b), { max: 1800 })) >= 0) await chooseMove(d, e, b, 0); };
      if (gone !== null) {
        if (gone & 1) for (const i of half(gone)) if (i !== lead[gone]) await d.A.w16(foeHp(i), 0);
        await faint(d, gone);
        await act();
        ready = ready && (await waitTurn(d, { fresh: true, max: 4 * 3600 })) && ((await d.A.r8(ABSENT)) & (1 << gone)) !== 0;
        await d.step(60); await enemyMoves(d, GROWL);
      }
      await hazard(d, foes ? 1 : 0, rock);
      const lasts = [teamA[1], teamB[1]];
      if (foes) { let kept = 0; for (const b of down) for (const i of half(b)) if (i !== lead[b] && (await d.A.r16(foeHp(i))) > 0) await d.A.w16(foeHp(i), kept++ ? 0 : 1); ready = ready && kept > 0; }
      else for (const e of [d.A, d.B]) for (let i = 0; i < 6; i++) if (lasts.includes(await speciesAt(e, i))) await e.w16(PLAYER_PARTY + i * MON.bytes + MON.hp, 1);
      for (const b of down) await faint(d, b);
      await act();

      const menus = [0, 0]; let seen = '', ended = false, entered = 0, went = false;
      for (let i = 0; i < 1500 && !ended && !went; i++) {
        for (const [k, e] of [d.A, d.B].entries()) if ((await e.r32(A.gMain + 4)) === CB2_PARTY_MENU) { menus[k]++; await pickInMenu(d, e, lasts[k]); }
        const hp = []; for (let b = 0; b < 4; b++) hp.push(await d.A.r16(A.gBattleMons + b * BM.bytes + BM.hp));
        const now = `script ${(await d.A.r32(IP)).toString(16)}, outcome ${await d.A.r8(OUTCOME)} and ${await d.B.r8(OUTCOME)}, absent ${await d.A.r8(ABSENT)}, hp ${hp}`;
        if (now !== seen && process.env.COOP_TRACE) console.log(`  (${n}) ${i} ${now}`);
        seen = now;
        for (const b of down) { const at = await d.A.r16(A.gBattlerPartyIndexes + b * 2); if (at !== lead[b]) entered |= 1 << b; }
        if (i % 3 === 0) { await d.A.keys(KEY.A); await d.B.keys(KEY.A); }
        await d.step(6); await d.A.keys(0); await d.B.keys(0); await d.step(6);
        went = down.every((b) => entered & (1 << b)) && (await turnSelect(d));
        ended = (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil';
      }
      const rA = await last(d.A), rB = await last(d.B);
      const got = `result A ${rA}, B ${rB}; screens A ${menus[0]}, B ${menus[1]}; sent out ${entered}; ${went ? 'ANOTHER TURN CAME; ' : ''}${seen}`;
      t.check(`(${n}) ${what}: the battle ends in both games`, ready && ended && rA === result && rB === result, `${ready ? '' : 'SETUP MISSING; '}wanted ${result}; ${got}${ended || went ? '' : `; ${(await d.diag()).slice(0, 700)}`}`);
      if (lasts.some(Boolean)) t.check(`(${n}) the last one did come in, chosen once by its player`,
        down.every((b) => entered & (1 << b)) && menus.join() === [0, 2].map((b) => (down.includes(b) ? 1 : 0)).join(), got);
    } finally { await d.close(); }
  };

  if (want(1)) await leg(1, 'A has nobody left and B\'s last one falls to the spikes', { teamA: [TREECKO], teamB: [MUDKIP, MARSHTOMP], gone: 0, down: [2], result: '2' });
  if (want(2)) await leg(2, 'B has nobody left and A\'s last one falls to the spikes', { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP], gone: 2, down: [0], result: '2' });
  if (want(3)) await leg(3, 'both last ones fall to the spikes together', { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP, MARSHTOMP], gone: null, down: [0, 2], result: '2' });
  if (want(4)) await leg(4, 'A has nobody left and B\'s only one falls to poison', { teamA: [TREECKO], teamB: [MUDKIP], gone: 0, down: [2], result: '2' });
  if (want(5)) await leg(5, 'an opponent has nobody left and the other\'s last one falls as it comes in', { teamA: [TREECKO, GROVYLE], teamB: [MUDKIP, MARSHTOMP], gone: 1, down: [3], result: '1', rock: CFRU });
  if (CFRU && want(6)) await leg(6, 'A has nobody left and B\'s last one falls to Stealth Rock', { teamA: [TREECKO], teamB: [MUDKIP, MARSHTOMP], gone: 0, down: [2], result: '2', rock: true });
}
