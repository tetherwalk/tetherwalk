// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-levelup: one of B's Pokémon levels up in the middle of the pair battle (B commands it, on the right) and may
// learn a move. The level box, the "delete a move?", the screen to choose which one to forget and the "stop
// learning?" appear in B's game (its player), not in A's (which runs the battle and waits); B chooses. Afterwards level,
// experience and moves match in both games, and at the end B goes back with their Pokémon like that. Two paths:
// (1) it learns: forgets Pound (slot 4) and learns Mud-Slap; (2) it does not learn: "no" and "yes, stop learning it".
// Invented memory setup (it does not exist in the game): A with a level 50 Treecko (Growl, Tackle); B with a Mudkip
// of level 5 at 1 experience point from 6, with Tackle, Growl, Water Gun and Pound and high stats (it knocks out an
// opponent with one Tackle); the opponents only with Growl. Single sections: COOP_P15=1,2
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, givePokemon, benchOptions, PLAYER_PARTY, MON as LAYOUT } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, strong, tap, inMain, fightToEnd, last, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { sym, fn, K, MAILBOX, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { rule } from './wild-exp-money-settings.mjs';

export const title = 'leveling up and learning a move in its player\'s game (learns / does not learn)';

const { TREECKO, MUDKIP } = SPECIES, WATER_GUN = 55, POUND = 1, MUD_SLAP = 189;
// the level B's Mudkip reaches and learns Mud-Slap at, and the experience one point before it (Medium Slow): 6 on Emerald and
// FireRed; an expansion hack's learnset (gSpeciesInfo's, read on the image in) teaches Water Gun at 6 and Mud-Slap at 9; Radical
// Red's (CFRU's own 3-byte gLevelUpLearnsets, read on the image in) Water Gun at 4 and Mud-Slap at 7
// PLACE.learner: a hack whose Mudkip row is empty on the image names another
// medium-slow species, the level it learns a move at and that move (both read off the image's learnset); PLACE.learnMove: a
// learnset that teaches Mudkip another move at that level
// (exp: the experience one point before `at` where the learner is not medium-slow at 6, 7 or 9: a game's Eevee at 17, every
// growth rate of that image being 5n^3/4)
const LEARNER = PLACE.learner ?? { species: MUDKIP, name: 'Mudkip', move: PLACE.learnMove?.id ?? MUD_SLAP,
  moveName: PLACE.learnMove?.name ?? 'Mud-Slap', at: PLACE.learnAt ?? 6 };
const LV = LEARNER.at, EXP = LEARNER.exp ?? { 6: 178, 7: 235, 9: 418 }[LV], MON_NAME = LEARNER.name, NEW = LEARNER.move, NEW_NAME = LEARNER.moveName;
// mailbox (patches/mailbox.h) and gBattleScripting (pret, bench only)
// (drawlvlupboxState and learnMoveState: +0x1E and +0x1F in pret, the data's K.BSCR_* where the struct differs: a game's 35, 36)
const MB = MAILBOX, LM_KIND = MB + 0x460, SCR = sym('gBattleScripting'), LVLBOX_STATE = SCR + (K.BSCR_LVLBOX_STATE ?? 0x1e), LEARN_STATE = SCR + (K.BSCR_LEARN_STATE ?? 0x1f);
const LM_WAIT = 0x10, BOX = 3, LEARN = 1, STOP = 2;
const MON = 3; // B's Mudkip, in the battle team (slots 3-5: B)

// the move that does nothing for A and the opponents: Growl, or PLACE's where Growl hurts; A's second move
// finishes the battle: Tackle, or PLACE.finishMove where the route pair brings a Pokemon no Normal move touches
const HARMLESS = PLACE.harmlessMove ?? GROWL, A_FINISH = PLACE.finishMove ?? TACKLE;

// level, experience and moves (givePokemon leaves the encryption key at 0: GAEM order; a game's flat 76-byte mon keeps them
// packed in words, as lib/game.mjs flatMon writes them)
async function monAt(e, i) {
  if (LAYOUT.flat) {
    const f = await e.rr(PLAYER_PARTY + i * LAYOUT.bytes, LAYOUT.bytes), w = (o) => f.readUInt32LE(o);
    const moves = [w(8) & 0x7FF, w(12) & 0x7FF, (w(12) >>> 11) & 0x7FF, (w(16) >>> 16) & 0x7FF];
    return { lvl: f[LAYOUT.level], exp: w(8) >>> 11, moves: moves.join('/') };
  }
  const b = await e.rr(PLAYER_PARTY + i * 100, 100);
  return { lvl: b[84], exp: b.readUInt32LE(36), moves: [0, 1, 2, 3].map((k) => b.readUInt16LE(44 + k * 2)).join('/') };
}
const str = (m) => `L${m.lvl} exp ${m.exp} [${m.moves}]`;

// With a delay, the move menu arrives after chooseMove's presses: A until battler b's controller finishes choosing
// (CONTROLLER_CHOOSEMOVE command in gBattleBufferA and not yet back in PlayerBufferRunCommand). The expansion keeps the buffers
// behind a pointer: gBattleResources->bufferA[battler] (include/battle.h struct BattleResources: nine pointers, then bufferA), at
// the record's BRES_BUFFER_A when it has one (decoded per image: 32 on a game, 36 on an expansion hack and a game)
const bufA = async (e, b) => (REC.engine === 'expansion' ? (await e.r32(sym('gBattleResources'))) + (K.BRES_BUFFER_A ?? 0x24) : sym('gBattleBufferA')) + b * 0x200;
const FUNCS = sym('gBattlerControllerFuncs'), CHOOSEMOVE = 20, PLAYER_RUN = fn('PlayerBufferRunCommand');
export async function confirmMove(d, e, b) {
  for (let i = 0; i < 12; i++) {
    await d.step(30);
    if ((await e.r8(await bufA(e, b))) !== CHOOSEMOVE || (await e.r32(FUNCS + b * 4)) === PLAYER_RUN) return true;
    await tap(d, e, KEY.A, 10);
  }
  return false;
}

// Waits for request `kind` to reach B and, if it is a yes/no, for it to accept keys (.5: the slave starts it when it has
// shown everything before; LM_RUN and learnMoveState = 1, waiting for the answer in the native command)
const LM_RUN = MB + 0x462;
async function untilAsked(d, kind, max = 3000) {
  for (let used = 0; used < max; used += 20) {
    if ((await d.B.r8(LM_KIND)) === kind
      && (kind === BOX || ((await d.B.r8(LM_RUN)) === 1 && (await d.B.r8(LEARN_STATE)) === 1))) return true;
    await d.step(20);
  }
  return false;
}

async function upToLearnPrompt(t, d, tag) {
  // exp_pair pinned at the game's own split (100): the setup counts the EXP to exactly one level-up, and the default is 175
  await rule(d, 'exp_pair', 100);
  await benchOptions(d); // the game's own EXP option on where the bench save has it off
  await givePokemon(d.A, strong(TREECKO, [[HARMLESS, 40], [A_FINISH, 35]]));
  await givePokemon(d.B, { species: LEARNER.species, level: LV - 1, exp: EXP, hp: 200, stat: 300, moves: [[TACKLE, 35], [GROWL, 40], [WATER_GUN, 25], [POUND, 35]] });
  await startBattle(d);
  await enemyMoves(d, HARMLESS);
  // PLACE.pair.tame: where the route pair is stronger than the level-up setup allows (FireRed's Ben and Colton, 10-11), the opponents'
  // battle level is lowered to 2 so the second one that falls gives less than the 57 points to level 7: only the first level-up is the test
  // The expansion's layout comes from the data (K.BM_BYTES, K.BM_LEVEL; pret's 0x58 and 0x2a elsewhere), and there a trainer's later
  // Pokemon come in at their party level,
  // so the enemy party's plain level byte (+84) is lowered too
  if (PLACE.pair.tame) {
    for (const b of [1, 3]) await d.A.w8(A.gBattleMons + b * (K.BM_BYTES ?? 0x58) + (K.BM_LEVEL ?? 0x2a), PLACE.pair.tame);
    //
    if (REC.engine === 'expansion') for (let i = 0; i < 6; i++) await d.A.w8(A.gEnemyParty + i * LAYOUT.bytes + (LAYOUT.flat ? LAYOUT.level : (K.MON_LEVEL ?? 84)), PLACE.pair.tame);
  }
  // where the opponents' stats follow the player's highest level (PLACE.foesScaleWhy: a game, 79 and 110 HP left after the
  // learner's Tackle) they all go to 1 HP in the master, so the learner's Tackle knocks one out (bench only, as ko-own-half and pair-last-mon-choice)
  if (PLACE.foesScaleWhy) {
    for (let i = 0; i < 6; i++) await d.A.w16(A.gEnemyParty + i * LAYOUT.bytes + LAYOUT.hp, 1);
    for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
  }
  // PLACE.pair.tameHp: where Tackle cannot knock out an opponent at all (a game's 58-60 pair), their HP drops too
  // and the ones still to come out (gEnemyParty: level +84, HP +86), or each 58-60 one carries the Mudkip through ten more level-ups
  if (PLACE.pair.tameHp) {
    for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * 0x58 + 0x28, PLACE.pair.tameHp);
    for (let i = 0; i < 6; i++) { await d.A.w8(A.gEnemyParty + i * 100 + 84, PLACE.pair.tame); await d.A.w16(A.gEnemyParty + i * 100 + 86, PLACE.pair.tameHp); }
  }
  // PLACE.pair.tameParty (Radical Red): its pair sends out three replacements at 10-12 and CFRU's scaled EXP of one of
  // them already gives several levels (Mudkip reached 12 and learned its level 10 and 12 moves): the master's gEnemyParty levels
  // (+84, the level a replacement enters with) are lowered too
  if (PLACE.pair.tameParty) for (let s = 0; s < 6; s++) await d.A.w8(A.gEnemyParty + s * 100 + 84, PLACE.pair.tame);
  await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
  const box = await untilAsked(d, BOX);
  const where = [await d.A.r8(LVLBOX_STATE), await d.A.r8(LM_KIND)];
  t.check(`(${tag}) ${MON_NAME} reaches level ${LV}: the level box appears in B and A waits (does not draw it)`, box && where[0] === LM_WAIT && where[1] === BOX,
    `B request ${box}; A box state ${where[0]}, request ${where[1]}${box ? '' : '; ' + await d.diag()}`);
  // B closes the box (two presses, as in the original)
  for (let i = 0; i < 10 && (await d.B.r8(LM_KIND)) === BOX; i++) await tap(d, d.B, KEY.A, 30);
  const ask = await untilAsked(d, LEARN, 1200);
  const a = await d.A.r8(LEARN_STATE), mA = await monAt(d.A, MON), mB = await monAt(d.B, MON);
  t.check(`(${tag}) "Delete an older move to make room for ${NEW_NAME}?" appears in B; A waits; both see the level ${LV} ${MON_NAME}`,
    ask && a === LM_WAIT && mA.lvl === LV && str(mA) === str(mB), `B request ${ask}; A state ${a}; A ${str(mA)}, B ${str(mB)}`);
  return ask;
}

async function ending(t, d, tag, moves) {
  const n = await fightToEnd(d);
  const rA = await last(d.A), rB = await last(d.B), mB = await monAt(d.B, 0);
  // taken: Pokémon that B took from the master's copy at the end (the one with the most experience: the one that leveled up)
  const taken = await d.B.lua('local r = coop.client.last_pair; return tostring(r and r.taken)');
  t.check(`(${tag}) they win and B goes back with their level ${LV} or higher ${MON_NAME} with [${moves}], the master's (experience included)`,
    rA === '1' && rB === '1' && mB.lvl >= LV && mB.moves === moves && taken === '1',
    `result A ${rA}, B ${rB} (${n} presses); B's ${MON_NAME} ${str(mB)}; taken from the master's copy ${taken}`);
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P15 || process.env.COOP_P15.split(',').includes(String(n));
  t.note(`invented setup: A with a level 50 Treecko; B with a level ${LV - 1} ${MON_NAME} 1 point from ${LV} with 4 moves (Tackle, Growl, Water Gun, Pound) and high stats; the opponents only with Growl`);

  // ---- (1) learns: forgets Pound
  if (want(1)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      if (await upToLearnPrompt(t, d, 1)) {
        await tap(d, d.B, KEY.A, 30); // yes
        const summary = await d.until(async () => !(await inMain(d.B)), { max: 300 });
        const aMain = await inMain(d.A);
        t.check('(1) "yes": the move choice screen opens in B; A stays in the battle', summary >= 0 && aMain, `B out of the battle ${summary >= 0}, A in the battle ${aMain}`);
        await d.step(120);
        // PLACE.forgetDowns: the presses from where the cursor starts to the 4th move (a game's screen: one more)
        for (let i = 0; i < (PLACE.forgetDowns ?? 3); i++) await tap(d, d.B, KEY.DOWN, 20);
        await tap(d, d.B, KEY.A, 30);
        await d.until(async () => (await d.B.r8(LM_KIND)) === 0 && (await inMain(d.B)), { max: 600 });
        await d.until(async () => (await monAt(d.A, MON)).moves.endsWith(`/${NEW}`) && (await monAt(d.B, MON)).moves.endsWith(`/${NEW}`), { max: 900 });
        const mA = await monAt(d.A, MON), mB = await monAt(d.B, MON), want4 = `${TACKLE}/${GROWL}/${WATER_GUN}/${NEW}`;
        t.check(`(1) B chooses Pound: it forgets it and learns ${NEW_NAME}; level, experience and moves equal in both`,
          mA.moves === want4 && str(mA) === str(mB), `A ${str(mA)}, B ${str(mB)}`);
        await ending(t, d, 1, want4);
      }
    } finally { await d.close(); }
  }

  // ---- (2) does not learn
  if (want(2)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      if (await upToLearnPrompt(t, d, 2)) {
        await tap(d, d.B, KEY.DOWN, 20); await tap(d, d.B, KEY.A, 30); // no
        const stop = await untilAsked(d, STOP, 1200);
        const a = await d.A.r8(LEARN_STATE);
        t.check(`(2) "no": "Stop trying to teach ${NEW_NAME}?" appears in B; A waits`, stop && a === LM_WAIT, `B request ${stop}; A state ${a}`);
        await tap(d, d.B, KEY.A, 30); // yes, stop learning it
        await d.until(async () => (await d.B.r8(LM_KIND)) === 0 && (await d.A.r8(LM_KIND)) === 0, { max: 600 });
        await d.step(300);
        const mA = await monAt(d.A, MON), mB = await monAt(d.B, MON), want4 = `${TACKLE}/${GROWL}/${WATER_GUN}/${POUND}`;
        // the experience that does not level up (another opponent fainted in the same turn) reaches B at the end of the battle
        t.check(`(2) it does not learn it: it keeps its 4 moves, level ${LV}; level and moves equal in both`,
          mA.moves === want4 && mA.lvl === LV && mB.lvl === LV && mB.moves === want4, `A ${str(mA)}, B ${str(mB)}`);
        await ending(t, d, 2, want4);
      }
    } finally { await d.close(); }
  }
}
