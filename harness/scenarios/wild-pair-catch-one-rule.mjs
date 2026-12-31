// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-catch-one-rule: catches in the wild pair battle. (1) With the "one" rule (the 4th generation's, setting `capture`; the
// default is "free", wild-pair-catch-free) and both wild Pokémon on the field, B's
// Ball is not thrown: the game's notice appears (gText_DadsAdvice) and the Ball is not spent. A knocks one out; with
// only one left, B throws a Ball from their bag and catches it: it goes to B's team, with the "nickname?" prompt and the Pokédex ("caught") in
// B's game; A waits on the battle screen and does not get it in their Pokédex. (2) With B's team full (6), the caught one
// goes to B's PC box. (3) A throws, the game that runs the battle: their Ball aims at the one in front, which already fell, and goes to the
// other; nickname and Pokédex in A.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), 2 Master Balls in
// B's bag (first slot of the Poké Balls pocket), and in the game that runs the battle (A) the left wild Pokémon with 1 HP and
// the right one with 999 (A's Razor Leaf knocks out one and not the other). Single sections: COOP_P18=1,2,3
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, MON, inOverworld, givePokemon, bagAt, setFlag, PLAYER_PARTY, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, inMain, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, dex, last, party, enemyPid, slotOf, CAUGHT } from './wild-pair-battle.mjs';
import { sym, fn, K, PLACE, REC, SPECIES } from '../lib/addr.mjs';

export const title = 'catches: "one" rule, not with two wild Pokémon; with one, B\'s Ball catches it for B (team or PC), nickname and Pokédex of B';
export const unlocked = true;

// the Master Ball's item id: pret's 1, 1.9.2's 4 (its items.h, K.ITEM_MASTER_BALL)
const { TREECKO, MUDKIP } = SPECIES, RAZOR_LEAF = 75, MASTER_BALL = K.ITEM_MASTER_BALL ?? 1;
// PLACE.ball: the battle menu has no BAG; the throw is the action menu's own shortcut key (R), which the
// game enables with a flag and which always throws a Poke Ball at the thrower's opponent in front (the other when it fell); in the
// wild the game gives the Ball back after the catch, so no throw changes a bag. A refused throw is a key press without effect.
export const SHORT = PLACE.ball?.key ? KEY[PLACE.ball.key] : 0;
let BALL = SHORT ? PLACE.ball.item : MASTER_BALL;
// another Ball for `balls` to put in the bag (wild-pair-catch-other-ball)
export const useBall = (item = SHORT ? PLACE.ball.item : MASTER_BALL) => { BALL = item; }; // no item: back to the usual one, for the scenarios after
// the bag is readable (PLACE.bag.balls placed on this game)
const BAG = !!(K.BAG_PTR || K.SB1_BAG);
// both games get the shortcut's flag (bench setup, as the game's own story would)
export async function armBall(d) { if (SHORT) for (const e of [d.A, d.B]) await setFlag(e, PLACE.ball.flag); }
// the first slot of the pocket the bench's Master Ball goes in (PLACE.bag.balls: Emerald's Poké Balls pocket, bagAt)
const SB2_KEY = K.SB2_KEY;
// pret (bench only): CB2 of the naming screen (nickname), gPokemonStoragePtr (boxes: struct BoxPokemon of 80 bytes at +4)
const NAMING = fn('CB2_NamingScreen'), STORAGE_PTR = sym('gPokemonStoragePtr');
// gBattlerControllerFuncs[2] in B = HandleInputChooseAction: B's menu accepts keys (pair-battle-items)
const CTRL_FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_ACTION = sym('HandleInputChooseAction#1'), ACTION_CURSOR = sym('gActionSelectionCursor');
const BAG_RUN = sym('CB2_BagMenuRun'), FADE_ACTIVE = sym('gPaletteFade+0x7');
// the open bag's pocket (PLACE.bag.ballsUiAt: Emerald's gBagPosition.pocket, FireRed's gBagMenuState.pocket at +6)
const BAG_POCKET = PLACE.bag?.ballsUiAt ? PLACE.bag.ballsUiAt() : null;
const menuB = async (d) => ((await d.B.r32(CTRL_FUNCS + 8)) & ~1) === CHOOSE_ACTION;
export const bagOpen = async (e) => ((await e.r32(A.gMain + 4)) & ~1) === BAG_RUN && !((await e.r8(FADE_ACTIVE)) & 0x80);

export async function balls(e, qty) {
  if (!BAG) return null;
  const at = await bagAt(e, PLACE.bag.balls), key = (await e.r32((await e.r32(A.gSaveBlock2Ptr)) + SB2_KEY)) & 0xffff;
  if (qty !== undefined) { await e.w16(at, BALL); await e.w16(at + 2, qty ^ key); }
  return (await e.r16(at + 2)) ^ key;
}
// `e` (battler b): BAG, Poké Balls pocket (right, once: the bag opens on the items one), the Master Ball, USE
export const menuOf = async (e, b) => ((await e.r32(CTRL_FUNCS + b * 4)) & ~1) === CHOOSE_ACTION;
export async function throwBall(d, e = d.B, b = 2, onTick = null) {
  await d.until(() => menuOf(e, b), { max: 3 * 3600 });
  if (SHORT) { // the shortcut: one key on the action menu (PLACE.ball)
    await tap(d, e, SHORT, 0);
    if (!onTick) await d.step(120);
    else for (let i = 0; i < 12; i++) { await onTick(); await d.step(10); }
    return true;
  }
  if ((await e.r8(ACTION_CURSOR + b)) !== 1) await tap(d, e, KEY.RIGHT);
  await tap(d, e, KEY.A);
  const open = await d.until(() => bagOpen(e), { max: 1800 });
  if (BAG_POCKET) {
    for (let p = await e.r8(BAG_POCKET), n = 0; p < PLACE.bag.ballsUi && n < 12; n++) {
      await tap(d, e, KEY.RIGHT, 40);
      p = await e.r8(BAG_POCKET);
    }
  }
  await tap(d, e, KEY.A, 40);
  if (!onTick) await tap(d, e, KEY.A, 120);
  else { await tap(d, e, KEY.A, 0); for (let i = 0; i < 12; i++) { await onTick(); await d.step(10); } }
  return open >= 0;
}
// The battle messages of both games (gDisplayedStringBattle, up to the text end), looked at on every tick
const DISPLAYED = sym('gDisplayedStringBattle'); // pret, bench only
export function texts(d) {
  const seen = { A: new Set(), B: new Set() };
  return {
    seen,
    async tick() {
      for (const [n, e] of [['A', d.A], ['B', d.B]]) {
        const b = await e.rr(DISPLAYED, 200), k = b.indexOf(0xff);
        seen[n].add(b.subarray(0, k < 0 ? 200 : k).toString('hex'));
      }
    },
    // those that come out the same in both and contain `bytes`
    both(bytes) { return [...seen.A].filter((x) => seen.B.has(x) && Buffer.from(x, 'hex').indexOf(Buffer.from(bytes)) >= 0); },
  };
}
// game text (English): A-Z 0xBB.., a-z 0xD5.., space 0x00
export const enc = (str) => [...str].map((c) => (c === ' ' ? 0 : c >= 'a' ? 0xd5 + c.charCodeAt(0) - 97 : 0xbb + c.charCodeAt(0) - 65));
const throwB = (d) => throwBall(d);
export const hp = async (e, b) => (await e.rr(A.gBattleMons + b * BM.bytes + BM.hp, 2)).readUInt16LE(0);
export async function setHp(e, b, v) { await e.w16(A.gBattleMons + b * BM.bytes + BM.hp, v); await e.w16(A.gBattleMons + b * BM.bytes + BM.maxHp, v); }

// Turn 1: A Razor Leaf (both opponents; knocks out the 1 HP one); B, Growl. Returns whether the left one fell and the right one did not.
// The turn's rolls are the game's Random(), whose value at that turn depends on how many frames the bench's network took, so
// they are pinned: A's accuracy +6 (Razor Leaf, 95 %, would miss the 1 HP one about 1 turn in 20)
// and the 999 HP one gets special defense 40 (Grass is a special type in Gen 3, so Razor Leaf's damage divides by the special
// defense, not the defense; with a level 2-4 one's own 5-7 a critical Razor Leaf, 1 in 8, does 1600-1800 to a Grass-neutral
// target such as FireRed's Rattata and knocks out both; with 40 it does under 300). pokeemerald-expansion splits physical and
// special by move (Razor Leaf is physical there), so on that engine the wall's defense gets 40 too; so does CFRU's, where
// PLACE.splitByMove says so (Radical Red) or PLACE.pair.strong does.
// a record whose test Pokémon are level 90 with stats 999 (PLACE.pair.strong: a CFRU game) needs the wall at 999 too: 40 would let one
// Razor Leaf do over 1000
const WALL_DEF = PLACE.pair?.strong ? 999 : 40;
export async function pinTurnRolls(d, attacker = 0, wall = 3) {
  // the five stats follow the species and the accuracy stage is the 7th stage (pret: species +0, stages +0x18; a game moves
  // both, +0x14 and +0x36: the pret offsets wrote its personality and status1 and pinned nothing)
  await d.A.w8(A.gBattleMons + attacker * BM.bytes + BM.stages + 6, 12); // statStages[STAT_ACC] = +6
  await d.A.w16(A.gBattleMons + wall * BM.bytes + BM.species + 0x0a, WALL_DEF); // spDefense
  if (REC.engine === 'expansion' || PLACE.splitByMove || PLACE.pair?.strong) await d.A.w16(A.gBattleMons + wall * BM.bytes + BM.species + 0x04, WALL_DEF); // defense
  await calmWild(d);
}
// PLACE.calmWild (Radical Red): the wild pair's own moves can stop the turn (a Fake Out flinches A before its Razor Leaf;
// A game's Vanillite taunts B and B's Growl is refused); both wild battlers keep only Growl, in the game that runs the battle
export async function calmWild(d) {
  if (PLACE.calmWild) for (const b of [1, 3]) for (let i = 0; i < 4; i++) {
    await d.A.w16(A.gBattleMons + b * BM.bytes + BM.moves + 2 * i, i ? 0 : GROWL);
    await d.A.w8(A.gBattleMons + b * BM.bytes + BM.pp + i, i ? 0 : 40);
  }
}
async function knockOne(d, refuse) {
  // where the route holds Sturdy Pokemon (PLACE.grass.sturdy, a game) 1 HP of 1 is full HP and survives the hit: only the HP
  if (PLACE.grass.sturdy) await d.A.w16(A.gBattleMons + BM.bytes + BM.hp, 1); else await setHp(d.A, 1, 1);
  await setHp(d.A, 3, 999);
  await pinTurnRolls(d);
  await chooseMove(d, d.A, 0, 0);
  let r = null;
  if (refuse) r = await refuse();
  await d.until(() => menuB(d), { max: 3 * 3600 });
  await chooseMove(d, d.B, 2, 0);
  await waitTurn(d, { fresh: true, max: 3 * 3600 });
  return { r, ko: (await hp(d.A, 1)) === 0 && (await hp(d.A, 3)) > 0 };
}

// After the Ball: the thrower `e` presses A up to the naming screen (Pokédex and "nickname?" -> YES), types a letter and accepts;
// then A until both are back. Meanwhile, check that the other does not leave the battle screen (neither Pokédex nor nickname).
export async function nickAndFinish(d, e = d.B, onTick = null) {
  const o = e === d.A ? d.B : d.A;
  let naming = false, aOff = 0;
  for (let i = 0; i < 300 && !naming; i++) {
    if (onTick) await onTick();
    if ((await e.r32(A.gMain + 4)) === NAMING) { naming = true; break; }
    if (!(await inMain(o)) && !(await inOverworld(o))) aOff++;
    if (await inOverworld(e)) break;
    await tap(d, e, KEY.A, 30);
  }
  const aWaits = naming && (await inMain(o));
  if (naming) {
    await d.step(120);
    await tap(d, e, KEY.A, 30); await tap(d, e, KEY.START, 30); await tap(d, e, KEY.A, 60);
  }
  for (let i = 0; i < 400; i++) {
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
    if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (onTick) await onTick();
    if (!(await inOverworld(e))) await tap(d, e, KEY.A, 20); else await d.step(20);
  }
  await d.step(60);
  return { naming, otherWaits: aWaits, otherOff: aOff };
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  const want = (n) => !process.env.COOP_P18 || process.env.COOP_P18.split(',').includes(String(n));
  const mvA = [[RAZOR_LEAF, 25], [GROWL, 40]], mvB = [[GROWL, 40], [TACKLE, 35]];

  // ---- (1) Ball refused with two; with one, B catches for their team
  if (want(1)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.A.lua('coop.client.pair.rules = { capture = "one" }'); // the battle rules are the master's
      await givePokemon(d.A, strong(TREECKO, mvA));
      await givePokemon(d.B, strong(MUDKIP, mvB));
      await balls(d.B, 2); await armBall(d);
      t.note('invented setup: A with a Treecko (Razor Leaf) and B with a Mudkip, level 50; 2 Master Balls in B\'s bag; in A, the left wild Pokémon with 1 HP and the right one with 999');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check('(1) wild pair battle in both', legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      // turn 1: B tries the Ball with both wild Pokémon on the field
      let refused = null;
      const k = await knockOne(d, async () => {
        const open = await throwB(d);
        await d.step(60);
        // the shortcut's refusal leaves B on the action menu (the key does nothing), the bag's shows the notice in the open bag
        const q = await balls(d.B), inBag = SHORT ? await menuB(d) : await bagOpen(d.B), who = await d.B.lua('return tostring(coop.client.box:u8("CATCH_WHO"))');
        // closes the notice and leaves the bag: B until the action menu returns
        for (let i = 0; i < 20 && !(await menuB(d)); i++) await tap(d, d.B, KEY.B, 40);
        refused = { open, q, inBag, who };
      });
      if (SHORT) t.check(`(1) with two wild Pokémon the Ball is not thrown: the ${PLACE.ball.key} shortcut does nothing (B stays on the action menu)${BAG ? ' and the bag keeps its Balls' : ''}`,
        refused?.open && (!BAG || refused.q === 2) && refused.inBag && refused.who === '0', JSON.stringify(refused));
      else t.check('(1) with two wild Pokémon the Ball is not thrown: the game\'s notice in B\'s bag and the Ball is not spent',
        refused?.open && refused.q === 2 && refused.inBag && refused.who === '0', JSON.stringify(refused));
      t.check('(1) A\'s Razor Leaf knocks out the left wild Pokémon and the right one remains', k.ko, `HP ${await hp(d.A, 1)} / ${await hp(d.A, 3)}`);
      // turn 2: B throws with a single wild Pokémon (the right one, battler 3)
      const sp = (await d.A.rr(A.gBattleMons + 3 * BM.bytes + BM.species, 2)).readUInt16LE(0);
      const s3 = await slotOf(d.B, 3), pid = await enemyPid(d.B, s3), nick0 = (await d.B.rr(A.gEnemyParty + s3 * MON.bytes + MON.nick, 10)).toString('hex');
      await chooseMove(d, d.A, 0, 1);
      const thrown = await throwB(d);
      const fin = await nickAndFinish(d);
      const r = [await last(d.A), await last(d.B)], q = await balls(d.B);
      const nB = await d.B.r8(PLAYER_PARTY_COUNT), got = await d.B.rr(PLAYER_PARTY + (nB - 1) * MON.bytes, MON.nick + 10);
      // PLACE.ball.free: the game gives the wild catch's Ball back, so the bag ends as it began
      const spent = PLACE.ball?.free ? 2 : 1;
      t.check(`(1) B throws their Ball with a single wild Pokémon and catches it (result "caught" in both); ${PLACE.ball?.free ? 'B\'s bag ends as it began (the game gives the Ball back)' : 'the Ball leaves B\'s bag'}`,
        r[0] === CAUGHT && r[1] === CAUGHT && (!BAG || q === spent), `result A ${r[0]}, B ${r[1]}; B's Balls ${q}${r[0] === CAUGHT ? '' : '; ' + await d.diag()}`);
      t.check('(1) the "nickname?" prompt and the naming screen appear in B; A waits on the battle screen',
        fin.naming && fin.otherWaits && fin.otherOff === 0, JSON.stringify(fin));
      const pA = await party(d.A);
      t.check('(1) the caught one goes to B\'s team (2nd slot), with the nickname B gave; A keeps their Treecko',
        nB === 2 && got.readUInt32LE(0) === pid && got.subarray(MON.nick, MON.nick + 10).toString('hex') !== nick0 && pA === `${TREECKO}` && (await last(d.B, 'given')) === '0',
        `B's team ${nB}, personality ${got.readUInt32LE(0).toString(16)} (expected ${pid.toString(16)}), nickname ${nick0} -> ${got.subarray(MON.nick, MON.nick + 10).toString('hex')}; A ${pA}`);
      if (PLACE.dexWhy) t.note(`(1) Pokédex: not on this game yet: ${PLACE.dexWhy}`);
      else {
        const own = [await dex(d.A, sp, 'owned'), await dex(d.B, sp, 'owned')];
        t.check('(1) Pokédex: "caught" only in B (the thrower)', own[0] === 0 && own[1] === 1, `species ${sp}: A ${own[0]}, B ${own[1]}`);
      }
    } finally { await d.close(); }
  }

  // ---- (2) B's team full: to their PC
  if (want(2)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mvA));
      for (let i = 0; i < 6; i++) await givePokemon(d.B, strong(MUDKIP, mvB, { slot: i, count: 6 }));
      await balls(d.B, 1); await armBall(d);
      const nameB = enc('BETA'), sb2B = await d.B.r32(A.gSaveBlock2Ptr);
      for (let i = 0; i < 8; i++) await d.B.w8(sb2B + i, i < nameB.length ? nameB[i] : 0xff);
      t.note('invented setup: A with a Treecko (Razor Leaf); B with 6 Mudkip and named BETA; 1 Master Ball in B\'s bag; the wild Pokémon\'s HP as in (1)');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const k = await knockOne(d);
      t.check('(2) pair battle and A knocks out one of the two wild Pokémon', legs >= 0 && turn && k.ko, turn ? `HP ${await hp(d.A, 1)} / ${await hp(d.A, 3)}` : await d.diag());
      const pid = await enemyPid(d.B, await slotOf(d.B, 3));
      await chooseMove(d, d.A, 0, 1);
      const tx = texts(d);
      const thrown = await throwBall(d, d.B, 2, tx.tick);
      const fin = await nickAndFinish(d, d.B, tx.tick);
      const used = tx.both(PLACE.usedByName === false ? enc('You used') : [...nameB, 0, ...enc('used')]), nick = tx.both(enc('nickname')), pc = tx.both(enc('PC'));
      // the words are English: on another language only the texts that name the thrower (BETA) are looked for
      const named = tx.both(nameB), en = REC.lang === 'en';
      t.check(`(2) texts in both games, equal: ${PLACE.usedByName === false ? '"You used" (the game\'s own, no name)' : '"BETA used" (the thrower\'s name, also in A)'}, the "nickname?" prompt and the "sent to the PC"`,
        en ? used.length > 0 && nick.length > 0 && pc.length > 0 : named.length > 0,
        `used ${used.length}, nickname ${nick.length}, PC ${pc.length}, naming BETA ${named.length}${en ? '' : ` (${REC.lang}: only the BETA ones count)`}; A ${[...tx.seen.A].length} texts, B ${[...tx.seen.B].length}`);
      const r = [await last(d.A), await last(d.B)], given = await last(d.B, 'given');
      const st = await d.B.r32(STORAGE_PTR);
      const boxPid = st >= 0x02000000 && st < 0x02040000 ? await d.B.r32(st + 4) : -1;
      const stA = await d.A.r32(STORAGE_PTR), boxA = stA >= 0x02000000 && stA < 0x02040000 ? await d.A.r32(stA + 4) : -1;
      t.check('(2) with B\'s team full, the caught one goes to B\'s PC box (not A\'s) and B keeps their 6',
        thrown && r[1] === CAUGHT && given === '1' && boxPid === pid && boxA !== pid && (await d.B.r8(PLAYER_PARTY_COUNT)) === 6,
        `result A ${r[0]}, B ${r[1]}; delivered ${given} (1 = PC); box 1 slot 1 of B ${boxPid.toString(16)} (expected ${pid.toString(16)}), of A ${boxA.toString(16)}; nickname in B ${fin.naming}${r[1] === CAUGHT ? '' : '; ' + await d.diag()}`);
    } finally { await d.close(); }
  }

  // ---- (3) A throws (the game that runs the battle): their Ball aims at the one in front, which already fell, and goes to the other; nickname and
  // Pokédex in A, the caught one to A's team
  if (want(3)) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, mvA));
      await givePokemon(d.B, strong(MUDKIP, mvB));
      await balls(d.A, 1); await armBall(d);
      t.note('invented setup: as (1), with the Master Ball in A\'s bag');
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const k = await knockOne(d);
      t.check('(3) pair battle and A knocks out the wild Pokémon on their left', legs >= 0 && turn && k.ko, turn ? `HP ${await hp(d.A, 1)} / ${await hp(d.A, 3)}` : await d.diag());
      const sp = (await d.A.rr(A.gBattleMons + 3 * BM.bytes + BM.species, 2)).readUInt16LE(0), pid = await enemyPid(d.A, await slotOf(d.A, 3));
      const thrown = await throwBall(d, d.A, 0);
      await d.until(() => menuB(d), { max: 3 * 3600 });
      await chooseMove(d, d.B, 2, 0);
      const fin = await nickAndFinish(d, d.A);
      const r = [await last(d.A), await last(d.B)], nA = await d.A.r8(PLAYER_PARTY_COUNT);
      const got = await d.A.rr(PLAYER_PARTY + (nA - 1) * MON.bytes, 4);
      const own = PLACE.dexWhy ? [1, 0] : [await dex(d.A, sp, 'owned'), await dex(d.B, sp, 'owned')]; // dexWhy: noted in (1)
      t.check('(3) A throws: catches the remaining one (the other opponent); "nickname?" in A with B waiting; to A\'s team; A\'s Pokédex',
        thrown && r[0] === CAUGHT && r[1] === CAUGHT && fin.naming && fin.otherWaits && nA === 2 && got.readUInt32LE(0) === pid
          && (await d.B.r8(PLAYER_PARTY_COUNT)) === 1 && (PLACE.dexWhy || (own[0] === 1 && own[1] === 0)),
        `result A ${r[0]}, B ${r[1]}; ${JSON.stringify(fin)}; A's team ${nA} (${got.readUInt32LE(0).toString(16)}, expected ${pid.toString(16)}); caught in the Pokédex: A ${own[0]}, B ${own[1]}${r[0] === CAUGHT ? '' : '; script A ' + (await d.A.r32(A.gBattlescriptCurrInstr)).toString(16) + ', B ' + (await d.B.r32(A.gBattlescriptCurrInstr)).toString(16) + '; bpi ' + (await d.A.rr(A.gBattlerPartyIndexes, 8)).toString('hex') + '; ' + await d.diag()}`);
    } finally { await d.close(); }
  }
}
