// SPDX-License-Identifier: GPL-3.0-or-later

// pair-last-mon-choice: the pair's side has a single Pokémon left standing of the 6 and each turn's action is chosen by a
// different player, taking turns. The one who has knocked out the fewest opponents in this battle starts; if tied, the player whose Pokémon it is.
// On each turn the menu appears only in the chooser's game; the other sees the battle and waits.
// The rule is the option last_mon_turns, off by default (a player with no
// Pokémon left watches); this scenario turns it on in the host's settings first, as a player who wants it does.
// (1) A knocks out an opponent on turn 1 and B's Mudkip faints from poison: A's Treecko is left (on the left). B has
//     knocked out fewer: B chooses on turn 2, A on 3, B on 4.
// (2) Nobody has knocked anyone out and A's Treecko faints from poison: B's Mudkip is left (on the right). Tie: its
//     player starts, B, on turn 2; A on 3; B on 4.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), 1 HP and poisoned the
// one that faints; the opponents only with Growl. To finish the cursors are set to FIGHT and Tackle and A is pressed in both.
// Where Growl hurts Tail Whip and Rock Throw instead, and the opponents at 1 HP (PLACE, see HARMLESS below).
// Single sections: COOP_P16=1,2
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, BM, inOverworld, givePokemon, battleMons, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, enemyMoves, chooseMove, strong, waitTurn, pairState, last, party, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { confirmMove } from './pair-battle-levelup.mjs';
import { sym, fn, MAILBOX, SPECIES, PLACE, K } from '../lib/addr.mjs';

export const title = 'the last Pokémon, in turns: one chooses each turn, whoever has knocked out the fewest starts';

const { TREECKO, MUDKIP } = SPECIES; // 277 and 283 on Emerald, national numbers on pokeemerald-expansion and a game
// pret (bench only): gBattlerControllerFuncs, HandleInputChooseAction (the player's action menu), LinkPartnerBufferRunCommand
const FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_ACTION = fn('HandleInputChooseAction#1'), PARTNER_RUN = fn('LinkPartnerBufferRunCommand');
export const MB = MAILBOX, C3_CUR = MB + 0x465, KO_A = MB + 0x468, C3_TURNS = MB + 0x46a;
// the move that does nothing and the one that knocks out: Growl and Tackle, or PLACE's where Growl hurts and a Normal move does not
// knock out every opponent
const HARMLESS = PLACE.harmlessMove ?? GROWL, KO_MOVE = PLACE.finishMove ?? TACKLE;

// Once the battle is on, in the master (A): the opponents only with the harmless move; where the walk to the trainer cures the
// poison (PLACE.fieldPoisonCures) it goes on battler `poisoned`; where the opponents' levels follow the player's highest
// (PLACE.foesScaleWhy) they all go to 1 HP, so the knockout move knocks one out (bench only, as ko-own-half and pair-battle-switches)
export async function battleSetup(d, poisoned) {
  await enemyMoves(d, HARMLESS);
  if (PLACE.fieldPoisonCures) await d.A.w32(A.gBattleMons + poisoned * BM.bytes + K.BM_STATUS1, 8);
  if (PLACE.foesScaleWhy) {
    for (let k = 0; k < 6; k++) await d.A.w16(A.gEnemyParty + k * MON.bytes + MON.hp, 1);
    for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
  }
}

// A replacement opponent (the next of the six, or one a CFRU game swaps in) brings its own moves: enemyMoves only reached the pair sent out
// first, and a real 58-60 attack killed the lone level-100 Treecko in 2 of 10 runs. So the opponents' slots are written
// again whenever a battler's moves are not the harmless one (a read per press round; the AI picks its slot at the turn's first frame)
export async function tame(d) {
  for (const b of [1, 3]) {
    const bm = A.gBattleMons + b * BM.bytes;
    if ((await d.A.r16(bm + BM.moves)) === HARMLESS && (await d.A.r16(bm + BM.moves + 6)) === HARMLESS) continue;
    for (let i = 0; i < 4; i++) { await d.A.w16(bm + BM.moves + 2 * i, HARMLESS); await d.A.w8(bm + BM.pp + i, 20); }
  }
}

// The option on (or off) in the host's game, and in force in the partner's (lib/coop.lua set_rule, as the portal's settings do)
export async function rule(d, k, v) {
  const lit = typeof v === 'string' ? `"${v}"` : String(v);
  const ok = await d.A.lua(`local ok, why = coop.client:set_rule("${k}", ${lit}, true); return tostring(ok) .. " " .. tostring(why)`).then((x) => x.startsWith("true") ? "true" : x);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// Who has battler b's action menu (waits up to 3600 frames: with a delay a turn takes long) and which controller the other game has
export async function chooser(d, b) {
  let who = 'nobody';
  await d.until(async () => {
    const a = (await d.A.r32(FUNCS + b * 4)) === CHOOSE_ACTION, bb = (await d.B.r32(FUNCS + b * 4)) === CHOOSE_ACTION;
    who = a && bb ? 'both' : a ? 'A' : bb ? 'B' : 'nobody';
    return a || bb;
  }, { max: 3600 });
  const other = who === 'A' ? d.B : who === 'B' ? d.A : null;
  const waits = other ? (await other.r32(FUNCS + b * 4)) === PARTNER_RUN : false;
  return { who, waits };
}

// With a delay, waitTurn can return before the poison ends turn 1: wait for the master to decide turn 2 in turns
export const lastAlone = (d) => d.until(async () => (await d.A.r8(C3_TURNS)) > 0, { max: 6000 });

// Turns 2-4 in turns with the harmless move (nobody faints); returns who chose each one
async function threeTurns(t, d, tag, b, want) {
  const got = [];
  for (let turn = 2; turn <= 4; turn++) {
    const c = await chooser(d, b);
    got.push(c);
    const e = c.who === 'A' ? d.A : c.who === 'B' ? d.B : null;
    if (!e) break;
    await tame(d);
    await chooseMove(d, e, b, 0); await confirmMove(d, e, b);
    await waitTurn(d, { fresh: true });
  }
  const turns = await d.A.r8(C3_TURNS);
  t.check(`(${tag}) turns 2, 3 and 4: ${want.join(', ')} choose (menu only in their game; the other waits)`,
    got.map((c) => c.who).join(',') === want.join(',') && got.every((c) => c.waits) && turns >= 3,
    `choosers ${got.map((c) => `${c.who}${c.waits ? '' : ' (the other does not wait)'}`).join(', ')}; turns decided in turns in the master ${turns} (the 5th already requested)`);
}

// FIGHT and the knockout move for battler b in both games (used by whoever chooses) and A until back in the world
const trace = [];
async function peek(d, n) {
  const raw = await d.A.rr(A.gBattleMons, 4 * BM.bytes);
  const row = [0, 1, 2, 3].map((i) => {
    const o = i * BM.bytes, mv = [0, 1, 2, 3].map((k) => raw.readUInt16LE(o + BM.moves + 2 * k)).join('/');
    return `b${i} sp${raw.readUInt16LE(o + BM.species)} hp${raw.readUInt16LE(o + BM.hp)} mv${mv}`;
  }).join(' | ');
  trace.push(`#${n} ${row}`);
  if (trace.length > 400) trace.shift();
}
async function finish(d, b, max = 1500) {
  let n = 0;
  for (; n < max; n++) {
    if (!(await inOverworld(d.A))) await tame(d);
    if (process.env.COOP_PAIR_LAST_MON_CHOICE_TRACE && n % 10 === 0) await peek(d, n);
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
    if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    for (const e of [d.A, d.B]) {
      if (!(await inOverworld(e))) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); await e.keys(KEY.A); }
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return n;
}

async function ending(t, d, tag, b, wantA, wantB) {
  // PLACE.pair.lastRounds: the press rounds one Pokémon needs against a stronger pair
  const n = await finish(d, b, PLACE.pair?.lastRounds ?? 1500);
  const rA = await last(d.A), rB = await last(d.B), pA = await party(d.A), pB = await party(d.B);
  t.check(`(${tag}) they win in both and each one goes back with their Pokémon`, rA === '1' && rB === '1' && pA === wantA && pB === wantB,
    `result A ${rA}, B ${rB} (${n} presses); teams A ${pA}, B ${pB}${rA === '1' ? '' : '; ' + await d.diag()}`);
  if (rA !== '1' && process.env.COOP_PAIR_LAST_MON_CHOICE_TRACE) for (const l of trace) t.note('trace ' + l);
  trace.length = 0;
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P16 || process.env.COOP_P16.split(',').includes(String(n));
  // PLACE.pair.noLevel: where one opponent levels a level-50 Pokémon up, both Pokémon are level 100
  const weak = { level: 50, exp: 117360, hp: 1, stat: 300, moves: [[HARMLESS, 40]], ...PLACE.pair?.noLevel };

  // ---- (1) by knockouts: B starts
  if (want(1)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await rule(d, 'last_mon_turns', true);
      await givePokemon(d.A, strong(TREECKO, [[HARMLESS, 40], [KO_MOVE, 35]], PLACE.pair?.noLevel));
      await givePokemon(d.B, { ...weak, species: MUDKIP });
      await d.B.w32(PLAYER_PARTY + MON.status, 8); // poisoned (the status word: +80, +56 in a flat mon)
      t.note(`invented setup (1): A with a level 50 Treecko (${HARMLESS}, ${KO_MOVE}); B with a 1 HP Mudkip, poisoned, only with ${HARMLESS}; the opponents only with ${HARMLESS} (moves by number)`);
      await startBattle(d);
      await battleSetup(d, 2);
      // turn 1: A the knockout move (knocks out an opponent), B the harmless one; the Mudkip faints from poison at the end
      await d.A.w8(MOVE_CURSOR, 1); // the knockout move (the move menu is not open yet: the arrow would not move it)
      await chooseMove(d, d.A, 0, 1); await confirmMove(d, d.A, 0);
      await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
      await waitTurn(d, { fresh: true });
      await lastAlone(d);
      const ko = [...(await d.A.rr(KO_A, 2))];
      t.check('(1) turn 1: A knocks out an opponent and B\'s Mudkip faints; only the Treecko is left', ko[0] === 1 && ko[1] === 0, `knockouts A ${ko[0]}, B ${ko[1]}; battlers (species:HP) ${await battleMons(d.A)}`);
      await threeTurns(t, d, 1, 0, ['B', 'A', 'B']);
      await ending(t, d, 1, 0, `${TREECKO}`, `${MUDKIP}`);
    } finally { await d.close(); }
  }

  // ---- (2) tie: the Pokémon's player starts
  if (want(2)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await rule(d, 'last_mon_turns', true);
      await givePokemon(d.A, { ...weak, species: TREECKO });
      await d.A.w32(PLAYER_PARTY + MON.status, 8);
      await givePokemon(d.B, strong(MUDKIP, [[HARMLESS, 40], [KO_MOVE, 35]], PLACE.pair?.noLevel));
      t.note(`invented setup (2): A with a 1 HP Treecko, poisoned, only with ${HARMLESS}; B with a level 50 Mudkip (${HARMLESS}, ${KO_MOVE}); the opponents only with ${HARMLESS} (moves by number)`);
      await startBattle(d);
      await battleSetup(d, 0);
      await chooseMove(d, d.A, 0, 0); await confirmMove(d, d.A, 0);
      await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
      await waitTurn(d, { fresh: true });
      await lastAlone(d);
      const ko = [...(await d.A.rr(KO_A, 2))];
      t.check('(2) turn 1: nobody knocks anyone out and A\'s Treecko faints; only B\'s Mudkip is left', ko[0] === 0 && ko[1] === 0, `knockouts A ${ko[0]}, B ${ko[1]}`);
      await threeTurns(t, d, 2, 2, ['B', 'A', 'B']);
      const cur = await d.A.r8(C3_CUR);
      t.note(`(2) who chooses the last turn in the master: ${cur === 1 ? 'A' : cur === 2 ? 'B' : cur}`);
      await ending(t, d, 2, 2, `${TREECKO}`, `${MUDKIP}`);
    } finally { await d.close(); }
  }
}
