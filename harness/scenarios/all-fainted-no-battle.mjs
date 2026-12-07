// SPDX-License-Identifier: GPL-3.0-or-later

// all-fainted-no-battle: a player whose Pokémon have all fainted never battles (alone or as a pair) and goes
// to the last heal place through the game's own whiteout; mid pair battle they watch, with no control of the partner's Pokémon. The
// FireRed, two players covers three cases:
// (1) Alone: A stands in the overworld with every Pokémon fainted (the state a won pair battle leaves when A's fell and B won). Without the rule
//     A would keep walking and a wild battle would start with A's 0 HP starter. Instead A whites out (another map, the party healed),
//     the trip costs no money (the pair did not lose), and B, on another map, is left alone.
// (2) Together: B's wild encounter beside such an A. It must not become a pair battle whose A half has nothing (the "?" ball and the
//     empty "Lv0" box): no pair battle starts with a half that has nothing standing: A is at its heal place, B battles.
// (3) Single-Pokémon teams: A's only Pokémon (1 HP, poisoned) faints on turn 1 of a pair battle and B's only Pokémon stands. The last-Pokémon
//     turn rule does not apply: B chooses every turn (A's game only
//     waits), A's party screen never opens, they win and A then goes to its heal place; B stays where the battle was.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), the HP written to 0 in (1) and (2) (the
// maximum kept, so the game's heal refills it), 1 HP and poisoned in (3); the opponents only with a harmless move (pair-last-mon-choice's battleSetup).
// Single sections: COOP_P474=1,2,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, inOverworld, givePokemon, warpVia, pos, posStr, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { strong, waitTurn, chooseMove, fightToEnd, startBattle, pairState, last, ABSENT, CB2_PARTY_MENU, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { battleSetup, chooser, tame, C3_TURNS } from './pair-last-mon-choice.mjs';
import { confirmMove } from './pair-battle-levelup.mjs';
import { bothToRoute101, route101Done, encounter, runBy, money } from './wild-pair-battle.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';

export const title = 'a player with every Pokémon fainted: no battle alone or as a pair, a spectator mid pair battle, then the heal place';
export const unlocked = true;

const { TREECKO, MUDKIP } = SPECIES;
const HARMLESS = PLACE.harmlessMove ?? GROWL, KO_MOVE = PLACE.finishMove ?? TACKLE;

// the party: [{ sp, hp, max }] (givePokemon does not encrypt; HP and its maximum are in the unencrypted tail)
export async function team(e) {
  const n = await e.r8(PLAYER_PARTY_COUNT), b = await e.rr(PLAYER_PARTY, 6 * MON.bytes);
  return Array.from({ length: n }, (_, i) => ({ sp: b.readUInt16LE(i * MON.bytes + MON.species), hp: b.readUInt16LE(i * MON.bytes + MON.hp),
    max: b.readUInt16LE(i * MON.bytes + MON.hp + 2) }));
}
const teamStr = (p) => p.map((m) => `${m.sp}:${m.hp}/${m.max}`).join(' ');
export const healed = (p) => p.length > 0 && p.every((m) => m.max > 0 && m.hp === m.max);
const standing = (p) => p.some((m) => m.sp && m.hp > 0);
// every party Pokémon of e to 0 HP, the maximum kept
export async function faintAll(e) {
  const n = await e.r8(PLAYER_PARTY_COUNT);
  for (let i = 0; i < n; i++) await e.w16(PLAYER_PARTY + i * MON.bytes + MON.hp, 0);
}
// e is free: in the overworld with no script and the controls open
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
// Up to `rounds` rounds of 20 frames: A pressed on e only while it is busy (a whiteout's message, the heal scene); stops once e has been
// busy and is free again. Returns { busy: e was ever busy, rounds }
export async function settle(d, e, rounds = 300) {
  let busy = false, n = 0;
  for (; n < rounds; n++) {
    if (await free(e)) { if (busy) break; } else { busy = true; await e.keys(KEY.A); }
    await d.step(4); await e.keys(0); await d.step(16);
  }
  return { busy, rounds: n };
}
// The pair battle's two halves in e's game (slots 0-2 and 3-5 of the battle party): does each hold a standing Pokémon?
async function halves(e) {
  const b = await e.rr(PLAYER_PARTY, 6 * MON.bytes);
  const up = (i) => b.readUInt16LE(i * MON.bytes + MON.species) !== 0 && b.readUInt16LE(i * MON.bytes + MON.hp) > 0;
  return [[0, 1, 2].some(up), [3, 4, 5].some(up)];
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_P474 || process.env.COOP_P474.split(',').includes(String(n));
  const mv = [[HARMLESS, 40], [KO_MOVE, 35]];

  // ---- (1) alone in the overworld with every Pokémon fainted
  if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      await route101Done(d.A); await route101Done(d.B);
      await warpVia(d.A, PLACE.grass.group, PLACE.grass.map, PLACE.grass.x, PLACE.grass.y, { adv: (n) => d.step(n) });
      await d.step(60);
      const p0 = await pos(d.A), pb0 = await pos(d.B), m0 = await money(d.A);
      await faintAll(d.A);
      t.note(`invented setup: A on the grass route with a level 50 Treecko at 0 HP (its maximum kept); B with a Mudkip on another map (${posStr(pb0)})`);
      const s = await settle(d, d.A, 300);
      const p1 = await pos(d.A), pa = await team(d.A), m1 = await money(d.A);
      t.check('(1) A, with every Pokémon fainted in the overworld, goes to its heal place through the game\'s whiteout: another map, the party healed',
        s.busy && p1 && (p1.group !== p0.group || p1.map !== p0.map) && healed(pa),
        `A ${posStr(p0)} -> ${posStr(p1)}; party ${teamStr(pa)}; busy ${s.busy}, rounds ${s.rounds}`);
      t.check('(1) the trip to the heal place costs no money (the whiteout\'s charge is given back)', m1 === m0, `money ${m0} -> ${m1}`);
      // the symptom to avoid: an A left standing with 0 HP walks the grass and a wild battle starts with its fainted Pokémon
      let battleNone = 'no battle';
      if (!healed(pa) && !(await standing(pa))) {
        const legs = await encounter(d, d.A, 60);
        await d.step(200);
        const pin = await team(d.A);
        battleNone = legs >= 0 && !(await inOverworld(d.A)) ? `a battle after ${legs} legs with party ${teamStr(pin)}` : 'no battle';
        if (!(await inOverworld(d.A))) await runBy(d, d.A, 0);
      }
      t.check('(1) no battle starts for A while no Pokémon of A\'s can fight', battleNone === 'no battle', battleNone);
      const pb1 = await pos(d.B);
      t.check('(1) B, on another map, is left where it was and free', pb1 && pb1.group === pb0.group && pb1.map === pb0.map && pb1.x === pb0.x && pb1.y === pb0.y
        && (await free(d.B)), `B ${posStr(pb0)} -> ${posStr(pb1)}`);
    } finally { await d.close(); }
  }

  // ---- (2) B's wild encounter beside an A with every Pokémon fainted
  if (want(2)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      await bothToRoute101(d, d.B);
      const p0 = await pos(d.A);
      await faintAll(d.A);
      t.note('invented setup: A and B together on the grass route; A with a level 50 Treecko at 0 HP (its maximum kept), B with a level 50 Mudkip; B walks the grass');
      const legs = await encounter(d, d.B, 80);
      await d.step(240);
      const st = [await pairState(d.A), await pairState(d.B)];
      const pair = st[0] === 'battle' || st[1] === 'battle';
      // The battle party's second half arrives with the link exchange of the start: measured 300-360 frames after the encounter at
      // 80/30 seed 1 (0 ms: within the 240 frames above). Wait for it up to 600 more frames; a half that is still empty after that is the defect.
      let hv = pair ? await halves(d.B) : null;
      for (let i = 0; pair && !(hv[0] && hv[1]) && i < 40; i++) { await d.step(15); hv = await halves(d.B); }
      const pa = await team(d.A);
      t.check('(2) B\'s encounter: no pair battle starts with a half that has nothing standing (the "?" ball, the "Lv0" box)',
        legs >= 0 && (!pair || (hv[0] && hv[1])), `legs ${legs}; pair A ${st[0]}, B ${st[1]}; halves standing ${JSON.stringify(hv)}; A's party ${teamStr(pa)}`);
      // the battle ends: B runs (a pair battle: B is battler 2; alone: battler 0)
      await runBy(d, d.B, pair ? 2 : 0);
      await settle(d, d.A, 300);
      const p1 = await pos(d.A), pa1 = await team(d.A);
      t.check('(2) A goes to its heal place, healed', p1 && (p1.group !== p0.group || p1.map !== p0.map) && healed(pa1), `A ${posStr(p0)} -> ${posStr(p1)}; party ${teamStr(pa1)}`);
    } finally { await d.close(); }
  }

  // ---- (3) single-Pokémon teams: A's only Pokémon faints mid pair battle, B's only one stands
  if (want(3)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const weak = { level: 50, exp: 117360, hp: 1, stat: 300, moves: [[HARMLESS, 40]], ...PLACE.pair?.noLevel };
      await givePokemon(d.A, { ...weak, species: TREECKO });
      await d.A.w32(PLAYER_PARTY + MON.status, 8); // poisoned
      await givePokemon(d.B, strong(MUDKIP, mv, PLACE.pair?.noLevel));
      t.note(`invented setup: A with a 1 HP Treecko, poisoned, only with ${HARMLESS}; B with a level 50 Mudkip (${HARMLESS}, ${KO_MOVE}); the opponents only with ${HARMLESS}`);
      const m0 = await money(d.A);
      await startBattle(d);
      const pb0 = await pos(d.B), p0 = await pos(d.A);
      await battleSetup(d, 0);
      await chooseMove(d, d.A, 0, 0); await confirmMove(d, d.A, 0);
      await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
      // turns 2-4: who has battler 2's action menu (B's Mudkip), and A's party screen
      let menuA = false;
      const got = [];
      for (let turn = 2; turn <= 4; turn++) {
        await waitTurn(d, { fresh: true });
        if ((await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU) menuA = true;
        const c = await chooser(d, 2);
        got.push(c);
        const e = c.who === 'A' ? d.A : c.who === 'B' ? d.B : null;
        if (!e) break;
        await tame(d);
        await chooseMove(d, e, 2, 0); await confirmMove(d, e, 2);
      }
      const turns = await d.A.r8(C3_TURNS), absent = await d.A.r8(ABSENT);
      t.check('(3) A\'s only Pokémon faints and A watches: B chooses its Mudkip\'s action on turns 2, 3 and 4 (A\'s game only waits), no turn in turns, no party screen for A',
        got.length === 3 && got.every((c) => c.who === 'B' && c.waits) && turns === 0 && !menuA,
        `choosers ${got.map((c) => `${c.who}${c.waits ? '' : ' (the other does not wait)'}`).join(', ')}; turns in turns ${turns}; A's party screen ${menuA}; absent ${absent}`);
      const n = await fightToEnd(d, { max: PLACE.pair?.lastRounds ?? 1500, each: () => tame(d) });
      const rA = await last(d.A), rB = await last(d.B);
      t.check('(3) B wins alone (gBattleOutcome 1 in both)', rA === '1' && rB === '1', `A ${rA}, B ${rB} (${n} presses)`);
      await settle(d, d.A, 400);
      const p1 = await pos(d.A), pa = await team(d.A), m1 = await money(d.A), pb1 = await pos(d.B);
      t.check('(3) after the win A goes to its heal place, healed, keeping its money and its share of the prize',
        p1 && (p1.group !== p0.group || p1.map !== p0.map) && healed(pa) && m1 >= m0, `A ${posStr(p0)} -> ${posStr(p1)}; party ${teamStr(pa)}; money ${m0} -> ${m1}`);
      t.check('(3) B carries on where the battle was', pb1 && pb1.group === pb0.group && pb1.map === pb0.map, `B ${posStr(pb0)} -> ${posStr(pb1)}`);
    } finally { await d.close(); }
  }
}

