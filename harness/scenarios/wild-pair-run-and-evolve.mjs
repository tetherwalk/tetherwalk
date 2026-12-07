// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-run-and-evolve: B running away and evolution after the battle. (1) The encounter is B's (B walks through the grass): 2v2 in both and
// B chooses RUN; it ends for both. (2) They win the wild battle and A's Treecko reaches level 16: it evolves in A's game, with
// the game's scene, while B stays in the world; no money and experience for each player. (3) The same with B's Mudkip,
// which B cancels the evolution of: it stays a Mudkip, level 16, and A sees nothing. (4) After a pair battle against
// trainers (Calvin and Rick, Route 102): A's Treecko evolves in their game when the trainer's script ends.
// (5) Like (2), but A is walking when the evolution could already start: it waits until they are still (never mid-step).
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon; the one that evolves, at
// level 15 1 experience point from 16), the test warp to Route 101 and, in (5), Repel (VAR_REPEL_STEP_COUNT) to
// walk through the grass without encounters and the evolution held in Lua (coop.test_hold_evo) until A is walking: without that it starts
// on the first free frame after the fade, before the player can take a step. Single sections: COOP_P19=1,2,3,4,5
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, setVar, PLAYER_PARTY, MON, partyMon, setRule as rule, benchOptions, BATTLE_MONS, BM } from '../lib/game.mjs';
import { waitTurn, pairState, strong, startBattle, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, runBy, last, money, party, RAN, WON } from './wild-pair-battle.mjs';
import { PLACE, K, SPECIES, MAILBOX } from '../lib/addr.mjs';

export const title = 'B running away (their encounter) and evolution in its player\'s game after the battle, also cancelled by B';
export const unlocked = true;

const { TREECKO, SCEPTILE, MUDKIP, SWAMPERT } = SPECIES, POUND = 1;
// A's evolver (PLACE.evolve) and B's (PLACE.evolveB): Treecko and Mudkip on Emerald; on FireRed Bulbasaur and Squirtle (FireRed
// cancels an evolution above Mew without the National Pokedex)
const GROVYLE = PLACE.evolve.to, EVO_A = PLACE.evolve.from, EVO_B = PLACE.evolveB.from;
const nameA = PLACE.evolve.names.split(' ')[0], nameB = PLACE.evolveB.names.split(' ')[0];
// level 15 one point from 16 (medium-slow growth: 2535 at 16)
// (an evolver's own growth where the place names it: PLACE.evolve.almost16, a game's slow Treecko, 5119)
const almost16 = (species) => ({ species, level: 15, exp: [PLACE.evolve, PLACE.evolveB].find((v) => v.from === species)?.almost16 ?? 2534,
  hp: 200, stat: 300, moves: [[GROWL, 40], [POUND, 35], [TACKLE, 35]] });
const REPEL_STEPS = K.VAR_REPEL_STEP_COUNT - 0x4000;
const moving = async (e) => (await e.r8(A.gPlayerAvatar + 2)) !== 0 || (await e.r8(A.gPlayerAvatar + 3)) !== 0;
// pret's 100 bytes (key 0: exp is Growth's plain second word), or a game's flat 76 (MON.flat: level +60, exp above bit 11 of +8)
const lvlExp = async (e, i = 0) => {
  if (MON.flat) { const m = await partyMon(e, i); return { lvl: m.level, exp: m.exp }; }
  const b = await e.rr(PLAYER_PARTY + i * 100, 100); return { lvl: b[84], exp: b.readUInt32LE(36) };
};

// The damaging move battler b fights with: slot 1, or slot 2 once slot 1 has no PP left (read in A's gBattleMons, which holds
// all four battlers). A Grudge-like ability empties the move that knocked its holder out (a game's wild Zorua on Route 101
// at 80/30: Tackle lost all its PP, and slot 1 kept answering "There's no PP left for this move." until the loop ran out;
//); with Pokémon of two damaging moves the fight goes on with the other one. Where both have PP it is slot 1, as before.
const moveSlot = async (d, b) => (BATTLE_MONS !== undefined && (await d.A.r8(BATTLE_MONS + b * BM.bytes + BM.pp + 1)) === 0 ? 2 : 1);

async function fightAndEvolve(d, owner, key, max = +process.env.COOP_P19MAX || 2500) {
  const other = owner === d.A ? d.B : d.A;
  let scene = false, otherLeft = false, n = 0;
  for (; n < max; n++) {
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B), so = await pairState(owner);
    if (owA && owB && so === 'nil' && (await pairState(other)) === 'nil') break;
    const evolving = so === 'evolve' && !(await inOverworld(owner));
    if (evolving) { scene = true; if (!(await inOverworld(other))) otherLeft = true; }
    if (!owA && !owB) {
      await d.A.w8(ACTION_CURSOR, 0); await d.A.w8(MOVE_CURSOR, await moveSlot(d, 0));
      await d.B.w8(ACTION_CURSOR + 2, 0); await d.B.w8(MOVE_CURSOR + 2, await moveSlot(d, 2));
    }
    for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(e === owner && evolving ? key : KEY.A);
    await d.step(4);
    await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return { scene, otherLeft, n };
}

export default async function (t, states) {
  // (4) is a trainer battle; the others start with a wild pair
  if (PLACE.wildWhy) t.note(`(1)-(3) and (5) not on this game yet: ${PLACE.wildWhy}`);
  const want = (n) => (n === 4 || !PLACE.wildWhy) && (!process.env.COOP_P19 || process.env.COOP_P19.split(',').includes(String(n)));
  const mv = [[GROWL, 40], [TACKLE, 35], [POUND, 35]];

  // ---- (1) B's encounter and B running away
  if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await benchOptions(d); // the game's EXP and evolution options on where the bench save has them off
      await givePokemon(d.A, strong(TREECKO, mv));
      await givePokemon(d.B, strong(MUDKIP, mv));
      t.note('invented setup: A with a Treecko and B with a Mudkip, level 50');
      await bothToRoute101(d, d.B);
      const legs = await encounter(d, d.B);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const st = [await pairState(d.A), await pairState(d.B)];
      t.check('(1) B\'s encounter starts the 2v2 in both', legs >= 0 && turn && st[0] === 'battle' && st[1] === 'battle',
        `legs ${legs}; pair A ${st[0]}, B ${st[1]}${turn ? '' : '; ' + await d.diag()}`);
      const rounds = await runBy(d, d.B, 2);
      const r = [await last(d.A), await last(d.B)];
      t.check('(1) B chooses RUN: the battle ends in both ("ran") and each one returns with their Pokémon',
        rounds >= 0 && r[0] === RAN && r[1] === RAN && (await party(d.A)) === `${TREECKO}` && (await party(d.B)) === `${MUDKIP}`,
        `rounds ${rounds}; result A ${r[0]}, B ${r[1]}${r[0] === RAN ? '' : '; ' + await d.diag()}`);
    } finally { await d.close(); }
  }

  // ---- (2) and (3): evolution in its player's game; in (3) they cancel it
  for (const [n, owner, keyName] of [[2, 'A', 'A'], [3, 'B', 'B']]) {
    if (!want(n)) continue;
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await benchOptions(d); // the game's EXP and evolution options on where the bench save has them off
      const e = owner === 'A' ? d.A : d.B, o = owner === 'A' ? d.B : d.A;
      const [spE, spO] = owner === 'A' ? [EVO_A, SWAMPERT] : [EVO_B, SCEPTILE];
      await givePokemon(e, almost16(spE));
      await givePokemon(o, strong(spO, mv));
      t.note(`invented setup: ${owner} with a level 15 ${spE === EVO_A ? nameA : nameB} 1 point from 16; the other with a level 50 ${spO === SWAMPERT ? 'Swampert' : 'Sceptile'}`);
      // where the place bounds the gain, the pair's own EXP settings
      const xr = PLACE.evolveRules;
      if (xr) {
        await rule(d, 'exp_mult', xr.exp_mult); await rule(d, 'exp_pair', xr.exp_pair); await rule(d, owner === 'A' ? 'exp_p1' : 'exp_p2', xr.own);
        t.note(`the pair's EXP settings bound the gain: every battle x${xr.exp_mult}%, the pair's x${xr.exp_pair}%, ${owner}'s x${xr.own}%`);
      }
      await bothToRoute101(d);
      const m0 = [await money(d.A), await money(d.B)], x0 = [await lvlExp(e), await lvlExp(o)];
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) wild pair battle`, legs >= 0 && turn, turn ? '' : await d.diag());
      const f = await fightAndEvolve(d, e, KEY[keyName]);
      const r = [await last(d.A), await last(d.B)], m1 = [await money(d.A), await money(d.B)], x1 = [await lvlExp(e), await lvlExp(o)];
      t.check(`(${n}) they win, no money; experience for each player`, r[0] === WON && r[1] === WON && m1[0] === m0[0] && m1[1] === m0[1]
        && x1[0].exp > x0[0].exp && x1[1].exp > x0[1].exp,
        `result A ${r[0]}, B ${r[1]}; money ${m0} -> ${m1}; exp ${owner} ${x0[0].exp} -> ${x1[0].exp} (level ${x1[0].lvl}), the other ${x0[1].exp} -> ${x1[1].exp}${r[0] === WON ? '' : '; ' + await d.diag()}`);
      const pe = await party(e), po = await party(o), ev = [await last(e, 'evolved'), await last(o, 'evolved')];
      if (owner === 'A') {
        t.check(`(2) A's ${PLACE.evolve.names.replace(' into ', ' evolves into ')} in A's game, with the game's scene; B stays in the world`,
          f.scene && !f.otherLeft && pe === `${GROVYLE}` && x1[0].lvl === 16 && po === `${SWAMPERT}` && ev[0] === '1' && ev[1] === 'nil',
          `scene in A ${f.scene}, B left the world ${f.otherLeft}; A ${pe} (level ${x1[0].lvl}), B ${po}; evolutions A ${ev[0]}, B ${ev[1]}`);
      } else {
        t.check(`(3) B's ${nameB} starts to evolve in B's game and B cancels it: it stays a ${nameB}, level 16; A stays in the world`,
          f.scene && !f.otherLeft && pe === `${EVO_B}` && x1[0].lvl === 16 && po === `${SCEPTILE}` && ev[0] === '1' && ev[1] === 'nil',
          `scene in B ${f.scene}, A left the world ${f.otherLeft}; B ${pe} (level ${x1[0].lvl}), A ${po}; evolutions B ${ev[0]}, A ${ev[1]}`);
      }
    } finally { await d.close(); }
  }

  // ---- (4) evolution after a battle against trainers
  if (want(4) && PLACE.pairEvolveWhy) t.note(`(4) not on this game yet: ${PLACE.pairEvolveWhy}`);
  else if (want(4)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await benchOptions(d); // the game's EXP and evolution options on where the bench save has them off
      // exp_pair pinned at the game's own split (100): FireRed's Ben and Colton at the default 175 carry A's Pokémon
      // past 16 to 17, and the check counts exactly one level-up
      await rule(d, 'exp_pair', 100);
      // PLACE.pairEvolve (optional): an evolver one point from its evolution level that the pair's EXP carries past it without a
      // move prompt; the check then counts at least one level-up, not exactly one
      const EV = PLACE.pairEvolve || PLACE.evolve, lv = EV.level ?? 15;
      await givePokemon(d.A, PLACE.pairEvolve ? { species: EV.from, level: lv, exp: EV.exp, hp: 999, stat: 999, moves: [[GROWL, 40], [POUND, 35]] } : almost16(EV.from));
      await givePokemon(d.B, strong(SWAMPERT, mv));
      t.note(`invented setup: A with a level ${lv} ${EV.names.split(' ')[0]} 1 point from ${lv + 1}; B with a level ${strong(SWAMPERT, mv).level} Swampert`);
      const ok = await startBattle(d);
      const f = await fightAndEvolve(d, d.A, KEY.A);
      const r = await last(d.A), pe = await party(d.A), x = await lvlExp(d.A), ev = [await last(d.A, 'evolved'), await last(d.B, 'evolved')];
      t.check(`(4) after beating ${PLACE.pair.names}, A's ${EV.names.replace(' into ', ' evolves into ')} in A's game; B stays in the world`,
        ok && r === WON && f.scene && !f.otherLeft && pe === `${EV.to}` && (PLACE.pairEvolve ? x.lvl > lv : x.lvl === lv + 1) && (await party(d.B)) === `${SWAMPERT}` && ev[0] === '1' && ev[1] === 'nil',
        `result ${r}; scene in A ${f.scene}, B left the world ${f.otherLeft}; A ${pe} (level ${x.lvl}, exp ${x.exp}); evolutions A ${ev[0]}, B ${ev[1]}${r === WON ? '' : '; ' + await d.diag()}`);
    } finally { await d.close(); }
  }

  // ---- (5) the evolution waits until A is still
  if (want(5)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await benchOptions(d); // the game's EXP and evolution options on where the bench save has them off
      await givePokemon(d.A, almost16(EVO_A));
      await givePokemon(d.B, strong(SWAMPERT, mv));
      t.note('invented setup: like (2); A with Repel to walk after the battle');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check('(5) wild pair battle', legs >= 0 && turn, turn ? '' : await d.diag());
      await d.A.lua(`local p = coop.client.pair; local pump = p._pump_evolve; coop.test_hold_evo = true
        p._pump_evolve = function(self, ...) if coop.test_hold_evo then return end return pump(self, ...) end`);
      // FIGHT in both until A returns to the world (looking at every frame to start walking at once)
      let back = false;
      for (let n = 0; n < 2500 && !back; n++) {
        if (!(await inOverworld(d.A)) && !(await inOverworld(d.B))) {
          await d.A.w8(ACTION_CURSOR, 0); await d.A.w8(MOVE_CURSOR, 1);
          await d.B.w8(ACTION_CURSOR + 2, 0); await d.B.w8(MOVE_CURSOR + 2, 1);
        }
        for (const e of [d.A, d.B]) if (!(await inOverworld(e))) await e.keys(KEY.A);
        await d.step(4); await d.A.keys(0); await d.B.keys(0);
        for (let i = 0; i < 14 && !back; i++) { await d.step(1); back = await inOverworld(d.A); }
      }
      await setVar(d.A, REPEL_STEPS, 200);
      // A walks right for 90 frames; then lets go. As soon as it walks, the evolution is released (while it keeps walking). Every
      // frame it is checked whether it walks and when the scene starts.
      let walked = 0, startedWalking = -1, released = -1, scene = -1, before = null;
      for (let f = 0; f < 600 && scene < 0; f++) {
        await d.A.keys(f < 90 ? KEY.RIGHT : 0);
        const mv0 = await moving(d.A);
        await d.step(1);
        if (!(await inOverworld(d.A))) { scene = f; before = mv0; break; }
        if (await moving(d.A)) { walked++; if (startedWalking < 0) startedWalking = f; }
        if (released < 0 && walked >= 8) { released = f; await d.A.lua('coop.test_hold_evo = false'); }
      }
      await d.A.lua('coop.test_hold_evo = false');
      await d.A.keys(0);
      const fin = await fightAndEvolve(d, d.A, KEY.A);
      const pe = await party(d.A);
      t.check('(5) A walks on returning: the evolution does not start mid-step; it waits until they are still and then appears in their game',
        back && released >= 0 && scene > released && before === false && pe === `${GROVYLE}` && (await last(d.A, 'evolved')) === '1',
        `return ${back}; frames walking ${walked} (from ${startedWalking}); evolution released at ${released}; scene at ${scene} (before ${before ? 'walking' : 'still'}); A ${pe}; rounds ${fin.n}`);
    } finally { await d.close(); }
  }
}
