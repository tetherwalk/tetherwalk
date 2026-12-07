// SPDX-License-Identifier: GPL-3.0-or-later

// ko-own-half: each player's own half. A's only Pokémon faints on the
// first turn; A has nothing left that can fight, so A is not given one of B's (before KS the shared team of 6 opened the party screen
// and A sent out and commanded one of B's): the game opens no party screen for A, A's side of the field stays empty (the battler is
// absent) and A watches. The battle goes on with B's Pokémon (it is lost only when both halves have fallen), they win it and the
// experience goes to B's save.
// Invented memory setup (it does not exist in the game): A with a level 100 Treecko, 1 HP, poisoned and with only
// Growl (it faints from the poison at the end of the first turn; at level 100 no EXP from a foe B knocks out first can level it
// up and refill its HP, as happened on FireRed at level 5); B with a level 50 Mudkip, Marshtomp and Swampert with Tackle.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM, MON } from '../lib/game.mjs';
import { sym, fn, PLACE, K, SPECIES } from '../lib/addr.mjs';

export const title = 'own half only (when one\'s only Pokémon faints, they watch: no party screen, the partner fights on and they win)';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// pret (bench only): CB2_UpdatePartyMenu, gBattlerPartyIndexes, gAbsentBattlerFlags
const CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu'), ABSENT = sym('gAbsentBattlerFlags');
const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc');
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d", r.outcome) or "nil"');
const party = async (e) => {
  const n = await e.r8(PLAYER_PARTY_COUNT), b = await e.rr(PLAYER_PARTY, 6 * MON.bytes), at = (i) => i * MON.bytes;
  // species and experience unencrypted: givePokemon leaves personality and id 0 (key 0, GAEM order); the flat struct is never encrypted
  const exp = (i) => (MON.flat ? b.readUInt32LE(at(i) + 8) >>> 11 : b.readUInt32LE(at(i) + 36));
  return Array.from({ length: n }, (_, i) => ({ sp: b.readUInt16LE(at(i) + MON.species), exp: exp(i), hp: b.readUInt16LE(at(i) + MON.hp) }));
};
const onField = async (e) => { const x = await e.rr(A.gBattlerPartyIndexes, 8); const m = await e.rr(A.gBattleMons, BM.bytes * 4);
  return [0, 2].map((b) => `${x.readUInt16LE(b * 2)}:${m.readUInt16LE(b * BM.bytes + BM.species)}`).join(' '); };

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await givePokemon(d.A, { species: SPECIES.TREECKO, level: 100, exp: 1059860, hp: 1, stat: 1, moves: [[45, 40]] });
    await d.A.w32(PLAYER_PARTY + MON.status, 8); // poisoned
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[33, 35]], count: 3, ...PLACE.pair.strong }; // a stronger pair's own
    for (const [slot, species] of [[0, SPECIES.MUDKIP], [1, SPECIES.MARSHTOMP], [2, SPECIES.SWAMPERT]]) await givePokemon(d.B, { ...strong, species, slot });
    t.note('invented setup: A with a level 100 Treecko (1 HP, poisoned, only Growl); B with a level 50 Mudkip, Marshtomp and Swampert with Tackle');
    // where the game has an "Auto Exp Gain" option the bench turns it on in both;
    // A game's level cap (20 with no badge) then gives B's level 50 Pokemon 1 EXP a knockout, still more than they had
    if (K.SB2_AUTO_EXP_GAIN) for (const e of [d.A, d.B]) { const at = (await e.r32(A.gSaveBlock2Ptr)) + K.SB2_AUTO_EXP_GAIN; await e.w8(at, (await e.r8(at)) | K.SB2_AUTO_EXP_GAIN_MASK); }
    const before = await party(d.B);
    for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n); // the route trainer sees A (Calvin; Ben on FireRed); with their pair
    for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
    await d.until(async () => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT, { max: 3600 });

    // both press A until the battle is over; A's party screen, A's empty side and a loss are watched
    let menu = false, absent = 0, field = null, lostEarly = false;
    for (let i = 0; i < 1500; i++) {
      const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
      if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      if ((await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU) menu = true;
      if (!field && !owA && ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT && ((await d.A.r8(ABSENT)) & 1)) {
        field = [await onField(d.A), await onField(d.B)];
        absent = await d.A.r8(ABSENT);
        // where the opponents' levels follow the player's highest (PLACE.foesScaleWhy) they go to 1 HP in the master (bench only)
        if (PLACE.foesScaleWhy) {
          for (let k = 0; k < 6; k++) await d.A.w16(A.gEnemyParty + k * MON.bytes + MON.hp, 1);
          for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
        }
      }
      if ((await d.A.r8(A.gBattleOutcome)) === 2) lostEarly = true;
      if (!owA) await d.A.keys(KEY.A);
      if (!owB) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('A\'s only Pokémon faints and A watches: no party screen for A, A\'s side stays empty (absent), no loss',
      !menu && field && (absent & 1) === 1 && !lostEarly, `party screen ${menu}; absent ${absent}; on the field (team:species, left right) A ${field?.[0]}, B ${field?.[1]}; lost early ${lostEarly}`);
    t.check('they win with B\'s Pokémon (gBattleOutcome 1 in both)', (await last(d.A)) === '1' && (await last(d.B)) === '1', `A ${await last(d.A)}, B ${await last(d.B)}`);
    const after = await party(d.B), pa = await party(d.A);
    const gained = after.some((m) => m.exp > (before.find((w) => w.sp === m.sp)?.exp ?? Infinity));
    t.check('B\'s Pokémon\'s experience goes to B\'s save; A keeps only their Treecko', after.length === 3 && gained &&
      pa.length === 1 && pa[0].sp === SPECIES.TREECKO, `B ${JSON.stringify(before)} -> ${JSON.stringify(after)}; A ${JSON.stringify(pa)}`);
  } finally { await d.close(); }
}
